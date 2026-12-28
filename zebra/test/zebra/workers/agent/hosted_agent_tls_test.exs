defmodule Zebra.Workers.Agent.HostedAgentTlsTest do
  @moduledoc """
  A machine has a certificate that it signed itself, without its address in it.
  """
  use ExUnit.Case

  alias Zebra.Workers.Agent.HostedAgent

  setup do
    # The key exists only for this test
    options =
      :public_key.pkix_test_data(%{server_chain: chain(), client_chain: chain()}).server_config

    {:ok, listener} = :ssl.listen(0, [:binary, active: false, reuseaddr: true] ++ options)
    {:ok, {_address, port}} = :ssl.sockname(listener)

    {:ok, listener: listener, port: port}
  end

  test "a job is sent to the machine", %{listener: listener, port: port} do
    machine = answer_once(listener, "HTTP/1.1 200 OK\r\ncontent-length: 2\r\n\r\n{}")

    assert :ok = HostedAgent.send("127.0.0.1", port, "token", "/jobs", ~s({"id":"☃"}))

    request = Task.await(machine)
    assert request =~ ~r{^POST /jobs HTTP/1.1\r\n}
    assert request =~ ~r{^content-type: application/json\r$}mi
    assert request =~ ~r{^authorization: Bearer token\r$}mi
    assert request =~ ~s(\r\n\r\n{"id":"☃"})
  end

  test "a machine that refuses the job", %{listener: listener, port: port} do
    machine =
      answer_once(
        listener,
        "HTTP/1.1 401 Unauthorized\r\ncontent-length: 20\r\n\r\nsignature is invalid"
      )

    assert {:error, {:ok, %{status_code: 401, body: "signature is invalid"}}} =
             HostedAgent.send("127.0.0.1", port, "token", "/jobs", "{}")

    Task.await(machine)
  end

  test "a machine that is late", %{listener: listener, port: port} do
    machine =
      Task.async(fn ->
        {:ok, socket} = :ssl.transport_accept(listener)
        {:ok, socket} = :ssl.handshake(socket)
        {:ok, _request} = :ssl.recv(socket, 0)
        :ssl.recv(socket, 0)
      end)

    {time, result} =
      :timer.tc(fn -> HostedAgent.send("127.0.0.1", port, "token", "/jobs", "{}") end)

    assert {:error, {:error, %HTTPoison.Error{reason: :timeout}}} = result
    assert time in 2_900_000..4_000_000
    assert {:error, :closed} = Task.await(machine)
  end

  test "a machine that doesn't close its side holds up nobody", %{listener: listener, port: port} do
    machine =
      Task.async(fn ->
        {:ok, socket} = :ssl.transport_accept(listener)
        {:ok, socket} = :ssl.handshake(socket)
        {:ok, _request} = :ssl.recv(socket, 0)
        Process.sleep(:infinity)
      end)

    {time, {:error, _timeout}} =
      :timer.tc(fn -> HostedAgent.send("127.0.0.1", port, "token", "/jobs", "{}") end)

    assert time in 2_900_000..4_000_000
    Task.shutdown(machine, :brutal_kill)
  end

  test "a machine that isn't there" do
    {:ok, listener} = :gen_tcp.listen(0, [])
    {:ok, port} = :inet.port(listener)
    :ok = :gen_tcp.close(listener)

    assert {:error, {:error, %HTTPoison.Error{reason: :econnrefused}}} =
             HostedAgent.send("127.0.0.1", port, "token", "/jobs", "{}")
  end

  defp chain,
    do: %{root: [key: {:rsa, 2048, 65_537}], intermediates: [], peer: [key: {:rsa, 2048, 65_537}]}

  defp answer_once(listener, answer) do
    Task.async(fn ->
      {:ok, socket} = :ssl.transport_accept(listener)
      {:ok, socket} = :ssl.handshake(socket)
      request = read(socket, "")
      :ok = :ssl.send(socket, answer)
      request
    end)
  end

  defp read(socket, request) do
    {:ok, data} = :ssl.recv(socket, 0, 5_000)
    request = request <> data
    if String.ends_with?(request, "}"), do: request, else: read(socket, request)
  end
end
