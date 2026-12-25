defmodule Scheduler.DatabaseTLSTest do
  @moduledoc "With TLS switched on, the service connects to a database that signs its own certificate."

  use ExUnit.Case

  @settings %{
    "DB_HOSTNAME" => "localhost",
    "DB_USERNAME" => "user",
    "DB_PASSWORD" => "password",
    "RABBITMQ_URL" => "amqp://localhost",
    "INTERNAL_API_URL_PLUMBER" => "localhost:1",
    "INTERNAL_API_URL_REPO_PROXY" => "localhost:1",
    "INTERNAL_API_URL_PROJECT" => "localhost:1",
    "INTERNAL_API_URL_REPOSITORY" => "localhost:1"
  }

  setup do
    before = Map.new(["POSTGRES_DB_SSL" | Map.keys(@settings)], &{&1, System.get_env(&1)})
    System.put_env(@settings)

    on_exit(fn ->
      for {key, value} <- before,
          do: if(value, do: System.put_env(key, value), else: System.delete_env(key))
    end)
  end

  for repo <- [Scheduler.PeriodicsRepo, Scheduler.FrontRepo] do
    test "#{inspect(repo)} uses TLS when it is switched on" do
      System.put_env("POSTGRES_DB_SSL", "true")
      connect(unquote(repo))

      assert_receive {:tls, startup}, 5_000
      assert startup =~ "user"
    end

    test "#{inspect(repo)} doesn't use TLS otherwise" do
      for value <- ["false", "", "1"] do
        System.put_env("POSTGRES_DB_SSL", value)
        connect(unquote(repo))

        assert_receive {:plain, startup}, 5_000
        assert startup =~ "user"
      end
    end
  end

  defp connect(repo) do
    port = start_database()
    config = "config/runtime.exs" |> Config.Reader.read!(env: :prod) |> get_in([:scheduler, repo])

    options =
      Keyword.merge(config, port: port, pool_size: 1, backoff_type: :stop, max_restarts: 0)

    Process.flag(:trap_exit, true)
    {:ok, _pid} = Postgrex.start_link(options)
  end

  # Answers like a database until the first message of the client, and tells the test how it came
  defp start_database do
    test = self()
    {:ok, listener} = :gen_tcp.listen(0, [:binary, active: false])
    {:ok, port} = :inet.port(listener)
    options = server_options()

    spawn_link(fn ->
      {:ok, socket} = :gen_tcp.accept(listener)
      {:ok, start} = :gen_tcp.recv(socket, 8, 5_000)
      send(test, answer(start, socket, options))
    end)

    port
  end

  # The request for TLS
  defp answer(<<8::32, 1234::16, 5679::16>>, socket, options) do
    :ok = :gen_tcp.send(socket, "S")
    {:ok, tls} = :ssl.handshake(socket, options, 5_000)
    {:ok, startup} = :ssl.recv(tls, 0, 5_000)
    {:tls, startup}
  end

  defp answer(start, socket, _options) do
    {:ok, rest} = :gen_tcp.recv(socket, 0, 5_000)
    {:plain, start <> rest}
  end

  defp server_options do
    certificate = [digest: :sha256, key: {:namedCurve, :secp256r1}]
    chain = %{root: certificate, intermediates: [], peer: certificate}

    %{server_config: config} =
      :public_key.pkix_test_data(%{server_chain: chain, client_chain: chain})

    config
  end
end
