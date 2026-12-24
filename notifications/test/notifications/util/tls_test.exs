defmodule Notifications.Util.TlsTest do
  use ExUnit.Case
  import Mock

  alias Notifications.Util.Tls
  alias Notifications.Workers.{Slack, Webhook}

  @cbc for cipher <- [:aes_128_cbc, :aes_256_cbc],
           mac <- [:sha, :sha256, :sha384],
           do: {cipher, mac}

  describe ".request_options" do
    test "an address without TLS has none" do
      assert Tls.request_options("http://example.com/hook") == []
    end

    test "the certificate and the name of the server are checked" do
      assert [ssl: options] = Tls.request_options("https://example.com:8443/hook")

      assert options[:verify] == :verify_peer
      assert length(options[:cacerts]) > 100
      assert options[:server_name_indication] == to_charlist("example.com")
      assert [match_fun: _] = options[:customize_hostname_check]
    end
  end

  describe "requests" do
    test "a server with a trusted certificate is reached" do
      {address, ca} = start_server("localhost")

      assert {:ok, %{status_code: 200, body: "ok"}} = request(address, cacerts: ca)
    end

    test "a server with an unknown certificate is refused" do
      {address, _ca} = start_server("localhost")

      assert {:error, %{reason: {:tls_alert, {:unknown_ca, _}}}} = request(address)
    end

    test "a certificate for another name is refused" do
      {address, ca} = start_server("example.com")

      assert {:error, %{reason: {:tls_alert, {_alert, text}}}} = request(address, cacerts: ca)

      assert to_string(text) =~ "hostname_check_failed"
    end

    test "a server that has only CBC ciphers is reached" do
      ciphers =
        Enum.filter(:ssl.cipher_suites(:all, :"tlsv1.2"), fn suite ->
          {suite.cipher, suite.mac} in @cbc and suite.key_exchange == :ecdhe_rsa
        end)

      assert ciphers != []

      {address, ca} = start_server("localhost", versions: [:"tlsv1.2"], ciphers: ciphers)

      assert {:ok, %{status_code: 200}} = request(address, cacerts: ca)
    end

    test "closing doesn't wait for a server that keeps the connection open" do
      {"https://localhost:" <> port, ca} = start_server("localhost")
      [ssl: options] = Tls.request_options("https://localhost")
      options = Keyword.merge(options, cacerts: ca, active: false)

      {:ok, socket} = :ssl.connect({127, 0, 0, 1}, String.to_integer(port), options)
      {time, :ok} = :timer.tc(fn -> :ssl.close(socket) end)

      assert time < 2_000_000
    end
  end

  describe "the workers use the options" do
    test "for webhooks and for Slack" do
      test = self()

      request = fn method, url, _body, _headers, options ->
        send(test, {method, url, options[:ssl][:cb_info], options[:ssl][:verify]})
        {:ok, %HTTPoison.Response{status_code: 200, body: "ok"}}
      end

      project = Support.Factories.Project.build()
      workflow = Support.Factories.Workflow.build(project)

      data = %{
        project: project,
        hook: Support.Factories.Hook.build(),
        workflow: workflow,
        pipeline: Support.Factories.Pipeline.build(project, workflow),
        blocks: [Support.Factories.Block.build()],
        organization: Support.Factories.Organization.build()
      }

      with_mock HTTPoison, request: request do
        settings = %{
          endpoint: "https://203.0.113.1/a",
          action: "",
          timeout: 0,
          retries: 0,
          secret: ""
        }

        Webhook.publish("id", settings, data)
        Slack.publish("id", "https://203.0.113.1/b", ["#dev"], data)
      end

      assert_received {:post, "https://203.0.113.1/a", {Tls.Transport, _, _, _, _}, :verify_peer}
      assert_received {:post, "https://203.0.113.1/b", {Tls.Transport, _, _, _, _}, :verify_peer}
    end
  end

  defp request(address, changes \\ []) do
    [ssl: options] = Tls.request_options(address)
    HTTPoison.request(:post, address, "{}", [], ssl: Keyword.merge(options, changes))
  end

  # Answers one request, and doesn't read or close the connection after that
  defp start_server(name, options \\ []) do
    san = {:Extension, {2, 5, 29, 17}, false, [dNSName: String.to_charlist(name)]}
    key = [digest: :sha256, key: {:rsa, 2048, 65_537}]
    chain = %{root: key, intermediates: [], peer: [extensions: [san]] ++ key}

    %{server_config: server, client_config: client} =
      :public_key.pkix_test_data(%{server_chain: chain, client_chain: chain})

    options = [ip: {127, 0, 0, 1}, active: false, reuseaddr: true] ++ options ++ server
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

    {"https://localhost:#{port}", client[:cacerts]}
  end
end
