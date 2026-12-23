defmodule PreFlightChecks.RuntimeConfigTest do
  @moduledoc """
  Opens a database connection with the settings of `config/runtime.exs` to a
  local listener that speaks the first messages of the Postgres protocol.
  """
  use ExUnit.Case, async: false

  @env %{
    "DB_HOSTNAME" => "localhost",
    "DB_USERNAME" => "checks_user",
    "DB_PASSWORD" => "a-password-for-this-test",
    "AMQP_URL" => "amqp://localhost:5672"
  }

  setup do
    {:ok, listener} = :gen_tcp.listen(0, [:binary, active: false, ip: {127, 0, 0, 1}])
    {:ok, port} = :inet.port(listener)
    [listener: listener, port: port]
  end

  for value <- [nil, "false", "", "TRUE", "1"] do
    test "the connection is not encrypted when POSTGRES_DB_SSL is #{inspect(value)}", context do
      connect(unquote(value), context.port)
      {:ok, socket} = :gen_tcp.accept(context.listener, 5_000)

      assert {:ok, startup} = :gen_tcp.recv(socket, 0, 5_000)
      assert startup_parameters(startup) == {"checks_user", "pre_flight_checks"}

      :ok = :gen_tcp.close(socket)
      stop_supervised!(:connection)
    end
  end

  test "a self-signed certificate is accepted when POSTGRES_DB_SSL is true", context do
    connect("true", context.port)
    {:ok, socket} = :gen_tcp.accept(context.listener, 5_000)

    assert {:ok, <<8::32, 1234::16, 5679::16>>} = :gen_tcp.recv(socket, 0, 5_000)
    :ok = :gen_tcp.send(socket, "S")

    assert {:ok, tls_socket} = :ssl.handshake(socket, self_signed_certificate(), 5_000)
    assert {:ok, startup} = :ssl.recv(tls_socket, 0, 5_000)
    assert startup_parameters(startup) == {"checks_user", "pre_flight_checks"}

    :ok = :ssl.close(tls_socket)
    stop_supervised!(:connection)
  end

  test "the service doesn't start without the address of the database or the broker" do
    for name <- Map.keys(@env) do
      assert_raise RuntimeError, "env variable #{name} is missing", fn ->
        @env |> Map.put(name, nil) |> read_config()
      end
    end
  end

  defp connect(ssl, port) do
    config = @env |> Map.put("POSTGRES_DB_SSL", ssl) |> read_config()
    options = Keyword.put(config[:pre_flight_checks][PreFlightChecks.EctoRepo], :port, port)
    start_supervised!(Supervisor.child_spec({Postgrex, options}, id: :connection))
  end

  defp read_config(env) do
    previous = Map.new(env, fn {name, _} -> {name, System.get_env(name)} end)
    put_env(env)

    try do
      Config.Reader.read!("config/runtime.exs", env: :prod)
    after
      put_env(previous)
    end
  end

  defp put_env(env) do
    Enum.each(env, fn
      {name, nil} -> System.delete_env(name)
      {name, value} -> System.put_env(name, value)
    end)
  end

  defp startup_parameters(<<_length::32, 3::16, 0::16, parameters::binary>>) do
    parameters =
      parameters
      |> String.split(<<0>>)
      |> Enum.chunk_every(2, 2, :discard)
      |> Map.new(fn [name, value] -> {name, value} end)

    {parameters["user"], parameters["database"]}
  end

  defp self_signed_certificate do
    %{cert: certificate, key: key} =
      :public_key.pkix_test_root_cert(~c"localhost",
        digest: :sha256,
        key: {:namedCurve, :secp256r1}
      )

    {type, der, :not_encrypted} = :public_key.pem_entry_encode(:ECPrivateKey, key)
    [cert: certificate, key: {type, der}]
  end
end
