defmodule Audit.GrpcEncryptorTest do
  use Support.DataCase

  import ExUnit.CaptureLog

  alias Audit.GrpcEncryptor
  alias InternalApi.Encryptor.{DecryptResponse, EncryptResponse}

  @url "127.0.0.1:50052"

  test "the text and the id of the organization reach the service, any bytes come back" do
    test = self()
    cypher = <<0, 255, 128, 10, 13>> <> "cypher"

    GrpcMock.stub(EncryptorMock, :encrypt, fn request, _stream ->
      send(test, {:encrypt, request.raw, request.associated_data})
      %EncryptResponse{cypher: cypher}
    end)

    GrpcMock.stub(EncryptorMock, :decrypt, fn request, _stream ->
      send(test, {:decrypt, request.cypher, request.associated_data})
      %DecryptResponse{raw: ~s({"key_id":"é"})}
    end)

    assert GrpcEncryptor.encrypt(~s({"key_id":"é"}), "org", url: @url) == {:ok, cypher}
    assert_receive {:encrypt, ~s({"key_id":"é"}), "org"}

    assert GrpcEncryptor.decrypt(cypher, "org", url: @url) == {:ok, ~s({"key_id":"é"})}
    assert_receive {:decrypt, ^cypher, "org"}
  end

  test "an error of the service, and settings without an address" do
    GrpcMock.stub(EncryptorMock, :encrypt, fn _request, _stream ->
      raise GRPC.RPCError, status: GRPC.Status.internal(), message: "no key"
    end)

    log =
      capture_log(fn ->
        assert {:error, {:error, %GRPC.RPCError{status: 13, message: "no key"}}} =
                 GrpcEncryptor.encrypt("text", "org", url: @url)
      end)

    assert log =~ "Failed to encrypt"

    capture_log(fn ->
      assert {:error, {:error, ":url cannot be empty"}} =
               GrpcEncryptor.encrypt("text", "org", url: "")

      assert {:error, {:error, "Missing :url option"}} = GrpcEncryptor.decrypt("text", "org", [])
    end)
  end

  test "a service that can't be reached is an error after five seconds" do
    log =
      capture_log(fn ->
        assert {result, time} = timed_encrypt(free_port())
        assert result == {:error, {:error, "Error when opening connection: :timeout"}}
        assert time in 4_500..6_500
      end)

    # The fake service of another test can still be writing its own lines, as GRPC.Server.
    errors = log |> String.split("\n") |> Enum.filter(&(&1 =~ "[error]"))
    assert [_] = Enum.reject(errors, &(&1 =~ "module=GRPC.Server"))
  end

  test "a service that starts within these five seconds is no error" do
    GrpcMock.stub(EncryptorMock, :encrypt, fn _request, _stream ->
      %EncryptResponse{cypher: "cypher"}
    end)

    port = free_port()

    spawn_link(fn ->
      Process.sleep(1_500)
      forward(port, 50_052)
    end)

    assert {{:ok, "cypher"}, time} = timed_encrypt(port)
    assert time in 1_500..4_500
  end

  test "a service that drops the connection is an error at once" do
    {:ok, listener} = :gen_tcp.listen(0, [])
    {:ok, port} = :inet.port(listener)

    spawn_link(fn ->
      for _ <- Stream.cycle([1]) do
        {:ok, socket} = :gen_tcp.accept(listener)
        :gen_tcp.close(socket)
      end
    end)

    capture_log(fn ->
      assert {{:error, {:error, _}}, time} = timed_encrypt(port)
      assert time < 1_500
    end)
  end

  # The limit is five seconds, and some versions of the client apply it twice
  test "a service that says nothing is an error after the time limit of the call" do
    {:ok, listener} = :gen_tcp.listen(0, [])
    {:ok, port} = :inet.port(listener)

    capture_log(fn ->
      assert {{:error, {:error, _}}, time} = timed_encrypt(port)
      assert time in 4_500..11_000
    end)
  end

  test "a call doesn't change how the caller handles exits" do
    GrpcMock.stub(EncryptorMock, :encrypt, fn _request, _stream ->
      %EncryptResponse{cypher: "cypher"}
    end)

    assert {:ok, _} = GrpcEncryptor.encrypt("text", "org", url: @url)
    assert Process.info(self(), :trap_exit) == {:trap_exit, false}
  end

  test "no connection stays open, also when the caller is stopped" do
    GrpcMock.stub(EncryptorMock, :encrypt, fn _request, _stream ->
      Process.sleep(20)
      %EncryptResponse{cypher: "cypher"}
    end)

    before = connections()

    for i <- 1..60 do
      caller = spawn(fn -> GrpcEncryptor.encrypt("text", "org", url: @url) end)

      if rem(i, 3) == 0 do
        Process.sleep(rem(i, 20))
        Process.exit(caller, :kill)
      end
    end

    assert eventually(fn -> connections() == before end)
  end

  defp timed_encrypt(port) do
    {time, result} =
      :timer.tc(fn -> GrpcEncryptor.encrypt("text", "org", url: "127.0.0.1:#{port}") end)

    {result, div(time, 1000)}
  end

  defp free_port do
    {:ok, socket} = :gen_tcp.listen(0, [])
    {:ok, port} = :inet.port(socket)
    :gen_tcp.close(socket)
    port
  end

  # Everything that arrives on one port goes to the other one, and back
  defp forward(from, to) do
    {:ok, listener} = :gen_tcp.listen(from, [:binary, active: true, reuseaddr: true])
    {:ok, client} = :gen_tcp.accept(listener)
    {:ok, server} = :gen_tcp.connect({127, 0, 0, 1}, to, [:binary, active: true])
    forward_all(client, server)
  end

  defp forward_all(client, server) do
    receive do
      {:tcp, ^client, data} -> :gen_tcp.send(server, data)
      {:tcp, ^server, data} -> :gen_tcp.send(client, data)
    end

    forward_all(client, server)
  end

  defp connections do
    Enum.count(Port.list(), &match?({:ok, {_, 50_052}}, :inet.peername(&1)))
  end

  defp eventually(check, tries \\ 100) do
    check.() || (tries > 0 && Process.sleep(50) == :ok && eventually(check, tries - 1))
  end
end
