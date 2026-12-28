defmodule Guard.OutgoingTlsTest do
  @moduledoc """
  HTTPS requests with the adapter that production uses, also to a server that doesn't answer when
  the connection is closed.
  """
  use ExUnit.Case

  @pool :outgoing_tls_test

  setup do
    :ok = :hackney_pool.start_pool(@pool, timeout: 500)
    on_exit(fn -> :hackney_pool.stop_pool(@pool) end)
  end

  for library <- [:tesla, :oauth2] do
    describe "the adapter of #{library}" do
      @describetag library: library

      test "closes an idle connection without holding up the pool", %{library: library} do
        {address, ca} = start_server("localhost")
        assert {:ok, %{status: 200, body: "ok"}} = get(library, address, cacerts: ca)
        send(:relay, :stop_forwarding)

        # The connection is idle for longer than the pool keeps it
        Process.sleep(800)
        {time, _count} = :timer.tc(fn -> :hackney_pool.count(@pool) end)

        assert time < 2_000_000
      end

      test "refuses an unknown certificate", %{library: library} do
        {address, _ca} = start_server("localhost")

        assert {:error, {:tls_alert, {:unknown_ca, _}}} = get(library, address, [])
      end

      test "refuses a certificate for another name", %{library: library} do
        {address, ca} = start_server("example.com")

        assert {:error, {:tls_alert, {_alert, text}}} = get(library, address, cacerts: ca)
        assert to_string(text) =~ "hostname_check_failed"
      end
    end
  end

  defp get(library, address, tls_options) do
    {adapter, options} = production_adapter(library)
    tls_options = Keyword.merge(options[:ssl_options] || [], tls_options)
    options = Keyword.merge(options, pool: @pool, ssl_options: tls_options)

    [] |> Tesla.client({adapter, options}) |> Tesla.get(address)
  end

  defp production_adapter(library) do
    case Config.Reader.read!("config/prod.exs", env: :prod)[library][:adapter] do
      {adapter, options} -> {adapter, options}
      adapter -> {adapter, []}
    end
  end

  # Answers one request
  defp start_server(name) do
    san = {:Extension, {2, 5, 29, 17}, false, [dNSName: String.to_charlist(name)]}
    key = [digest: :sha256, key: {:rsa, 2048, 65_537}]
    chain = %{root: key, intermediates: [], peer: [extensions: [san]] ++ key}

    %{server_config: server, client_config: client} =
      :public_key.pkix_test_data(%{server_chain: chain, client_chain: chain})

    options = [ip: {127, 0, 0, 1}, active: false, reuseaddr: true] ++ server
    {:ok, listener} = :ssl.listen(0, options)
    {:ok, {_, port}} = :ssl.sockname(listener)

    start_supervised!(
      {Task,
       fn ->
         {:ok, socket} = :ssl.transport_accept(listener)

         with {:ok, socket} <- :ssl.handshake(socket),
              {:ok, _request} <- :ssl.recv(socket, 0) do
           :ssl.send(socket, "HTTP/1.1 200 OK\r\ncontent-length: 2\r\n\r\nok")
         end

         Process.sleep(:infinity)
       end}
    )

    {"https://localhost:#{start_relay(port)}", client[:cacerts]}
  end

  # Between the client and the server, because a TLS server of Erlang always answers a close
  defp start_relay(port) do
    options = [:binary, ip: {127, 0, 0, 1}, active: false, exit_on_close: false]
    {:ok, listener} = :gen_tcp.listen(0, options)
    {:ok, relay_port} = :inet.port(listener)

    start_supervised!(
      {Task,
       fn ->
         Process.register(self(), :relay)
         {:ok, client} = :gen_tcp.accept(listener)
         {:ok, server} = :gen_tcp.connect({127, 0, 0, 1}, port, [:binary, active: true])
         :ok = :inet.setopts(client, active: true)
         forward(client, server)
       end},
      id: :relay
    )

    relay_port
  end

  defp forward(client, server) do
    receive do
      {:tcp, ^client, data} -> :gen_tcp.send(server, data)
      {:tcp, ^server, data} -> :gen_tcp.send(client, data)
      {:tcp_closed, _socket} -> Process.sleep(:infinity)
      :stop_forwarding -> Process.sleep(:infinity)
    end

    forward(client, server)
  end
end
