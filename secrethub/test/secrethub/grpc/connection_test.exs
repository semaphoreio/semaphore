defmodule Secrethub.Grpc.ConnectionTest do
  use ExUnit.Case

  alias InternalApi.Encryptor.{EncryptRequest, EncryptResponse}
  alias InternalApi.Encryptor.Encryptor.Stub
  alias Secrethub.Grpc.Connection

  @request %EncryptRequest{raw: "1", associated_data: "n"}

  setup do
    {:ok, endpoint: Application.fetch_env!(:secrethub, Secrethub.Encryptor)[:url]}
  end

  test "gives the answer, and leaves nothing behind in the caller", %{endpoint: endpoint} do
    links = Process.info(self(), :links)

    for _ <- 1..20 do
      assert {:ok, %EncryptResponse{}} = Connection.with_channel(endpoint, &encrypt/1)
    end

    assert Process.info(self(), :links) == links
    assert Process.info(self(), :trap_exit) == {:trap_exit, false}
    assert Process.info(self(), :monitors) == {:monitors, []}
    assert Process.info(self(), :message_queue_len) == {:message_queue_len, 0}
    wait_until(fn -> connections(endpoint) == 0 end)
  end

  test "carries a request and an answer of 6 MB", %{endpoint: endpoint} do
    raw = :crypto.strong_rand_bytes(6_000_000)

    assert {:ok, %{cypher: cypher}} =
             Connection.with_channel(endpoint, &Stub.encrypt(&1, %{@request | raw: raw}))

    assert byte_size(cypher) >= 6_000_000
  end

  test "tries for five seconds to connect" do
    {time, result} =
      :timer.tc(fn -> Connection.with_channel("127.0.0.1:1", fn _ -> flunk("connected") end) end)

    assert result == {:error, :timeout}
    assert time in 4_500_000..6_000_000
    assert_raise RuntimeError, fn -> Connection.with_channel!("127.0.0.1:1", & &1) end
  end

  test "raises in the caller what the call raises", %{endpoint: endpoint} do
    assert_raise ArgumentError, "no", fn ->
      Connection.with_channel(endpoint, fn _ -> raise ArgumentError, "no" end)
    end

    wait_until(fn -> connections(endpoint) == 0 end)
  end

  test "a connection that ends during the call is an error of the call", %{endpoint: endpoint} do
    result =
      Connection.with_channel(endpoint, fn channel ->
        Process.exit(channel.adapter_payload.conn_pid, :kill)
        encrypt(channel)
      end)

    assert {:error, %GRPC.RPCError{}} = result
  end

  test "a connection that breaks at any moment ends the call at once" do
    endpoint = breaking_service()
    call = fn _ -> :timer.tc(fn -> Connection.with_channel(endpoint, &encrypt/1) end) end

    for {:ok, {time, result}} <-
          Task.async_stream(1..800, call, max_concurrency: 40, timeout: 60_000) do
      assert {:error, _reason} = result
      assert time < 6_000_000
    end
  end

  test "a caller that is stopped leaves no connection behind", %{endpoint: endpoint} do
    callers =
      for i <- 1..60 do
        caller =
          spawn(fn -> for _ <- 1..20, do: Connection.with_channel(endpoint, &encrypt/1) end)

        Process.send_after(self(), {:stop, caller}, rem(i * 7, 100))
        caller
      end

    for caller <- callers do
      receive do: ({:stop, ^caller} -> Process.exit(caller, :kill))
    end

    wait_until(fn -> connections(endpoint) == 0 end)
  end

  test "a service has more than five seconds for its first word", %{endpoint: endpoint} do
    slow = slow_proxy(endpoint, 6_000)
    assert {:ok, %EncryptResponse{}} = Connection.with_channel(slow, &encrypt/1)
  end

  defp encrypt(channel), do: Stub.encrypt(channel, @request, timeout: 10_000)

  defp connections(endpoint) do
    port = endpoint |> String.split(":") |> List.last() |> String.to_integer()
    Enum.count(Port.list(), &match?({:ok, {_, ^port}}, :inet.peername(&1)))
  end

  defp wait_until(condition, tries \\ 100) do
    cond do
      condition.() -> :ok
      tries == 0 -> flunk("Nothing happened in 5 seconds")
      true -> Process.sleep(50) && wait_until(condition, tries - 1)
    end
  end

  # Closes each connection after up to 1.5 ms, which is while the request is sent
  defp breaking_service do
    {:ok, listener} = :gen_tcp.listen(0, [:binary, active: false, backlog: 500])
    {:ok, port} = :inet.port(listener)

    for i <- 1..8 do
      start_supervised!(Supervisor.child_spec({Task, fn -> break(listener) end}, id: {:break, i}))
    end

    "127.0.0.1:#{port}"
  end

  defp break(listener) do
    {:ok, client} = :gen_tcp.accept(listener)
    wait_until_time(System.monotonic_time(:microsecond) + :rand.uniform(1_500))
    :gen_tcp.close(client)
    break(listener)
  end

  # A sleep takes at least a millisecond
  defp wait_until_time(time) do
    if System.monotonic_time(:microsecond) < time, do: wait_until_time(time)
  end

  defp slow_proxy(endpoint, milliseconds) do
    [host, port] = String.split(endpoint, ":")
    {:ok, listener} = :gen_tcp.listen(0, [:binary, active: false])
    {:ok, own_port} = :inet.port(listener)

    start_supervised!(
      {Task,
       fn ->
         {:ok, client} = :gen_tcp.accept(listener)
         Process.sleep(milliseconds)
         address = String.to_charlist(host)
         {:ok, service} = :gen_tcp.connect(address, String.to_integer(port), [:binary])
         :ok = :inet.setopts(client, active: true)
         forward(client, service)
       end}
    )

    :ok = :gen_tcp.controlling_process(listener, self())
    "127.0.0.1:#{own_port}"
  end

  defp forward(client, service) do
    receive do
      {:tcp, ^client, data} -> :gen_tcp.send(service, data) && forward(client, service)
      {:tcp, ^service, data} -> :gen_tcp.send(client, data) && forward(client, service)
      _closed -> :ok
    end
  end
end
