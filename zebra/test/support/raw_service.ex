defmodule Support.RawService do
  @moduledoc """
  A gRPC service without a gRPC library. It keeps the exact bytes of each request, and it can
  behave in ways that a server library doesn't allow.

  The callback gets the name of the call and the encoded request, and returns one of

    * `{:ok, encoded_response}`
    * `{:error, status, message}`
    * `{:wait, milliseconds, result}`, which answers later
    * `:close`, which ends the connection instead of answering
    * `:silence`, which never answers
  """

  @preface "PRI * HTTP/2.0\r\n\r\nSM\r\n\r\n"
  @data 0
  @headers 1
  @settings 4
  @goaway 7
  @acknowledged 1
  @end_stream 1
  @end_headers 4

  @doc """
  Starts the service for one test and returns its address. The process that called this function
  gets a message for every request, `{:request, name, encoded_request, headers}`, and one for
  every connection that is over, `:disconnected`.
  """
  def start(callback, port \\ 0) do
    test = self()

    {:ok, listener} =
      :gen_tcp.listen(port, [:binary, active: false, packet: :raw, reuseaddr: true, backlog: 100])

    {:ok, port} = :inet.port(listener)
    acceptor = spawn(fn -> accept(listener, test, callback) end)
    :ok = :gen_tcp.controlling_process(listener, acceptor)

    ExUnit.Callbacks.on_exit(fn -> Process.exit(acceptor, :kill) end)

    "127.0.0.1:#{port}"
  end

  @doc "An address where nobody listens."
  def closed_address do
    {:ok, listener} = :gen_tcp.listen(0, [])
    {:ok, port} = :inet.port(listener)
    :ok = :gen_tcp.close(listener)

    "127.0.0.1:#{port}"
  end

  @doc "An address where each connection is dropped after some time, up to this many microseconds."
  def dropping_address(longest) do
    {:ok, listener} = :gen_tcp.listen(0, [:binary, active: false, backlog: 100])
    {:ok, port} = :inet.port(listener)

    acceptors = for _ <- 1..8, do: spawn(fn -> drop(listener, longest) end)
    :ok = :gen_tcp.controlling_process(listener, hd(acceptors))
    ExUnit.Callbacks.on_exit(fn -> Enum.each(acceptors, &Process.exit(&1, :kill)) end)

    "127.0.0.1:#{port}"
  end

  @doc "Changes the address of a service for one test."
  def use_address(key, address) do
    before = Application.fetch_env!(:zebra, key)
    Application.put_env(:zebra, key, address)
    ExUnit.Callbacks.on_exit(fn -> Application.put_env(:zebra, key, before) end)
  end

  defp drop(listener, longest) do
    {:ok, socket} = :gen_tcp.accept(listener)
    wait_until(System.monotonic_time(:microsecond) + :rand.uniform(longest))
    :gen_tcp.close(socket)
    drop(listener, longest)
  end

  # Process.sleep/1 is too coarse for this
  defp wait_until(time), do: if(System.monotonic_time(:microsecond) < time, do: wait_until(time))

  defp accept(listener, test, callback) do
    {:ok, socket} = :gen_tcp.accept(listener)

    connection =
      spawn_link(fn ->
        receive do
          :ready -> serve(socket, test, callback)
        end

        send(test, :disconnected)
      end)

    :ok = :gen_tcp.controlling_process(socket, connection)
    send(connection, :ready)
    accept(listener, test, callback)
  end

  defp serve(socket, test, callback) do
    with {:ok, @preface} <- :gen_tcp.recv(socket, byte_size(@preface)) do
      :ok =
        :gen_tcp.send(socket, [frame(@settings, 0, 0, ""), frame(@settings, @acknowledged, 0, "")])

      read(socket, %{test: test, callback: callback, hpack: :cow_hpack.init(), calls: %{}})
    end
  end

  defp read(socket, state) do
    with {:ok, <<size::24, type, flags, _::1, stream::31>>} <- :gen_tcp.recv(socket, 9),
         {:ok, payload} <- read_payload(socket, size) do
      handle(type, flags, stream, payload, socket, state)
    end
  end

  defp read_payload(_socket, 0), do: {:ok, ""}
  defp read_payload(socket, size), do: :gen_tcp.recv(socket, size)

  defp handle(@headers, flags, stream, payload, socket, state) do
    {headers, hpack} = :cow_hpack.decode(payload, state.hpack)
    calls = Map.put(state.calls, stream, {Map.new(headers), ""})
    continue(flags, stream, socket, %{state | hpack: hpack, calls: calls})
  end

  defp handle(@data, flags, stream, payload, socket, state) do
    calls = Map.update!(state.calls, stream, fn {headers, body} -> {headers, body <> payload} end)
    continue(flags, stream, socket, %{state | calls: calls})
  end

  defp handle(@goaway, _flags, _stream, _payload, socket, _state), do: :gen_tcp.close(socket)
  defp handle(_type, _flags, _stream, _payload, socket, state), do: read(socket, state)

  defp continue(flags, stream, socket, state) do
    if Bitwise.band(flags, @end_stream) == @end_stream do
      {{headers, <<0, _size::32, request::binary>>}, calls} = Map.pop!(state.calls, stream)
      name = headers[":path"] |> String.split("/") |> List.last()
      send(state.test, {:request, name, request, headers})
      reply(state.callback.(name, request), stream, socket, %{state | calls: calls})
    else
      read(socket, state)
    end
  end

  defp reply(:close, _stream, socket, _state), do: :gen_tcp.close(socket)

  defp reply(:silence, _stream, socket, state), do: read(socket, state)

  defp reply({:wait, time, result}, stream, socket, state) do
    Process.sleep(time)
    reply(result, stream, socket, state)
  end

  defp reply({:ok, response}, stream, socket, state) do
    start =
      headers(stream, @end_headers, [{":status", "200"}, {"content-type", "application/grpc"}])

    data = frame(@data, 0, stream, <<0, byte_size(response)::32, response::binary>>)
    finish = headers(stream, @end_headers + @end_stream, [{"grpc-status", "0"}])

    answer(socket, state, [start, data, finish])
  end

  defp reply({:error, status, message}, stream, socket, state) do
    fields = [
      {":status", "200"},
      {"content-type", "application/grpc"},
      {"grpc-status", Integer.to_string(status)},
      {"grpc-message", message}
    ]

    answer(socket, state, [headers(stream, @end_headers + @end_stream, fields)])
  end

  defp answer(socket, state, frames) do
    :gen_tcp.send(socket, frames)
    read(socket, state)
  end

  # Without the table of earlier headers, so that each answer can be read alone
  defp headers(stream, flags, fields) do
    block =
      for {name, value} <- fields do
        <<0, byte_size(name), name::binary, byte_size(value), value::binary>>
      end

    frame(@headers, flags, stream, block)
  end

  defp frame(type, flags, stream, payload),
    do: [<<IO.iodata_length(payload)::24, type, flags, 0::1, stream::31>>, payload]
end
