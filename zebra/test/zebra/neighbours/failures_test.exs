defmodule Zebra.Neighbours.FailuresTest do
  @moduledoc """
  What a call returns when the other service refuses, hangs up, is late or can't be reached.
  """
  use Zebra.DataCase

  alias Support.{Neighbours, RawService}

  # These calls have no answer of their own for a connection that can't be opened
  @no_connection_raises [
    :quotas,
    :repository,
    :projects,
    :permissions,
    :occupy,
    :release,
    :agent_types,
    :occupy_self_hosted,
    :release_self_hosted,
    :stop_self_hosted
  ]

  test "a service that refuses" do
    Neighbours.use_address(RawService.start(fn _name, _request -> {:error, 7, "not for you"} end))

    for call <- Neighbours.calls() do
      assert {call, expected(call, "not for you")} == {call, result(call)}
    end
  end

  test "a service that ends the connection" do
    Neighbours.use_address(RawService.start(fn _name, _request -> :close end))

    for call <- Neighbours.calls() do
      {time, result} = :timer.tc(fn -> result(call) end)
      assert {call, expected(call, :any)} == {call, without_text(result)}
      assert {call, true} == {call, time < 2_000_000}
    end
  end

  test "a service that doesn't find the record" do
    Neighbours.use_address(RawService.start(fn _name, _request -> {:error, 5, "gone"} end))

    assert {:stop_job_processing, "Repository 'repository' not found"} =
             Neighbours.call(:repository)

    assert {:error, %GRPC.RPCError{status: 5}} = Neighbours.call(:occupy)
  end

  test "a service that can't be reached is tried for some seconds" do
    Neighbours.use_address(RawService.closed_address())

    results =
      Neighbours.calls()
      |> Enum.map(fn call -> Task.async(fn -> {call, :timer.tc(fn -> result(call) end)} end) end)
      |> Task.await_many(30_000)

    for {call, {time, result}} <- results do
      if call in @no_connection_raises do
        assert {call, :raised} == {call, result}
      else
        # The clients that pass the error on have a text here, there was no call
        expected = with {:error, :rpc_error} <- expected(call, :any), do: {:error, :text}
        assert {call, expected} == {call, without_text(result)}
      end

      assert {call, true} == {call, time in 4_000_000..7_000_000}
    end
  end

  test "a service that is there again in the meantime" do
    "127.0.0.1:" <> port = address = RawService.closed_address()
    Neighbours.use_address(address)

    call = Task.async(fn -> Neighbours.call(:log_token) end)
    Process.sleep(1_500)

    RawService.start(
      fn "GenerateToken", _request -> {:ok, <<10, 5, "token">>} end,
      String.to_integer(port)
    )

    assert {:ok, "token"} = Task.await(call, 10_000)
  end

  test "a connection ends with the process that made the call" do
    Neighbours.use_address(RawService.start(fn _name, _request -> {:ok, <<10, 5, "token">>} end))

    for _ <- 1..20 do
      assert {:ok, "token"} = Task.await(Task.async(fn -> Neighbours.call(:log_token) end))
      assert_receive :disconnected, 1_000
    end
  end

  defp result(call) do
    # Some calls exit with their caller
    Task.async(fn ->
      Process.flag(:trap_exit, true)

      try do
        Neighbours.call(call)
      rescue
        _error -> :raised
      catch
        :exit, _reason -> :raised
      end
    end)
    |> Task.await(20_000)
  end

  defp without_text({:error, %GRPC.RPCError{}}), do: {:error, :rpc_error}
  defp without_text({:error, text}) when is_binary(text), do: {:error, :text}
  defp without_text(result), do: result

  defp expected(call, text)
       when call in [:machines, :org_machines, :features, :org_features, :quotas, :occupy],
       do:
         if(text == :any,
           do: {:error, :rpc_error},
           else: {:error, %GRPC.RPCError{status: 7, message: text}}
         )

  defp expected(call, text)
       when call in [
              :release,
              :agent_types,
              :occupy_self_hosted,
              :release_self_hosted,
              :stop_self_hosted
            ],
       do: if(text == :any, do: {:error, :text}, else: {:error, text})

  defp expected(:hook, _text), do: {:ignore, :error}
  defp expected(:cache, _text), do: {:ok, nil}
  defp expected(:projects, _text), do: {:ok, []}

  defp expected(call, :any) when call in [:target, :permissions, :secret_settings],
    do: {:error, :text}

  defp expected(:target, _text),
    do: {:error, "Unable to verify access to deployment target target"}

  defp expected(:permissions, _text),
    do:
      {:error,
       "Something went wrong. Please try again later. If the issue still persists contact support."}

  defp expected(:secret_settings, _text) do
    {:error,
     "Something went wrong while loading secrets. Please try again later. If the issue still persists contact support."}
  end

  defp expected(_call, _text), do: {:error, :communication_error}
end
