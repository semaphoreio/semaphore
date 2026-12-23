defmodule Auth.ErrorReporterTest do
  use ExUnit.Case

  defmodule Endpoint do
    @moduledoc false
    use Plug.Router

    plug(:match)
    plug(:dispatch)

    post "/api/1/envelope" do
      {:ok, body, conn} = read_body(conn)
      send(:error_reporter_test, {:report, body})
      send_resp(conn, 200, ~s({"id":"1"}))
    end

    match _ do
      send_resp(conn, 404, "not found")
    end
  end

  setup do
    Process.register(self(), :error_reporter_test)

    start_supervised!({Plug.Cowboy, scheme: :http, plug: Endpoint, options: [port: 4999]})

    for {key, value} <- [
          dsn: "http://public:secret@localhost:4999/1",
          included_environments: [:test]
        ] do
      before = Application.get_env(:sentry, key)
      Application.put_env(:sentry, key, value)
      on_exit(fn -> Application.put_env(:sentry, key, before) end)
    end

    FunRegistry.set!(Fake.AuthenticationService, :authenticate_with_cookie, fn _, _ ->
      raise GRPC.RPCError, status: :internal, message: "backend failed"
    end)

    FunRegistry.set!(Fake.OrganizationService, :describe, fn _, _ ->
      %InternalApi.Organization.DescribeResponse{
        status: %InternalApi.ResponseStatus{code: :OK},
        organization: %InternalApi.Organization.Organization{org_id: "org", org_username: "rt"}
      }
    end)

    Cachex.reset(:grpc_api_cache)
    :ok
  end

  test "an error in a request is reported, without the cookie and the token" do
    {:ok, socket} = :gen_tcp.connect(~c"localhost", 4000, [:binary, active: false])

    :gen_tcp.send(socket, [
      "GET /exauth/x HTTP/1.1\r\nHost: rt.semaphoretest.test\r\nConnection: close\r\n",
      "Cookie: _s2_something_=the-cookie\r\nAuthorization: Basic the-token\r\n\r\n"
    ])

    assert {:ok, "HTTP/1.1 500 Internal Server Error" <> _} = :gen_tcp.recv(socket, 0, 5_000)

    assert [_ | _] = reports = reports(5_000)

    for body <- reports do
      assert [%{"type" => _, "value" => _}] = event(body)["exception"]
      refute body =~ "the-cookie"
      refute body =~ "the-token"
    end
  end

  test "a crash in a process of its own is reported" do
    spawn(fn -> raise "crash in a process" end)

    assert_receive {:report, body}, 5_000
    assert [%{"value" => "crash in a process"}] = event(body)["exception"]
    assert event(body)["tags"] == %{"application" => "auth"}
  end

  test "a report that arrived is not sent again" do
    spawn(fn -> raise "crash that is reported once" end)

    assert_receive {:report, _}, 5_000
    # a report that seems to have failed is sent again after two seconds
    refute_receive {:report, _}, 3_000
  end

  test "the answer of the server, and a server that can't be reached" do
    post = &Sentry.Config.client().post(&1, [{"Content-Type", "text/plain"}], "report")

    assert {:ok, 200, headers, ~s({"id":"1"})} = post.("http://localhost:4999/api/1/envelope")
    assert {"server", "Cowboy"} in headers
    assert_receive {:report, "report"}

    assert {:ok, 404, _, "not found"} = post.("http://localhost:4999/other")
    assert {:error, _} = post.("http://localhost:1/api/1/envelope")
  end

  test "nothing is sent to a server with a certificate that isn't trusted" do
    key = [key: {:rsa, 2048, 65_537}]
    chain = %{root: key, intermediates: [], peer: key}

    %{server_config: certificate, client_config: trust} =
      :public_key.pkix_test_data(%{server_chain: chain, client_chain: chain})

    options = [port: 4998, cipher_suite: :strong] ++ Keyword.take(certificate, [:cert, :key])
    start_supervised!({Plug.Cowboy, scheme: :https, plug: Endpoint, options: options})

    # the server works, for a client that trusts it
    trust = [server_name_indication: :net_adm.localhost(), cacerts: trust[:cacerts]]
    assert {:ok, socket} = :ssl.connect(~c"localhost", 4998, trust, 5_000)
    :ssl.close(socket)

    post = &Sentry.Config.client().post(&1, [], "report")
    assert {:error, {:tls_alert, _}} = post.("https://localhost:4998/api/1/envelope")
    refute_received {:report, _}
  end

  defp reports(timeout) do
    receive do
      {:report, body} -> [body | reports(500)]
    after
      timeout -> []
    end
  end

  # headers of the envelope, headers of the item, and the event, one line each
  defp event(body), do: body |> String.split("\n") |> Enum.at(2) |> Jason.decode!()
end
