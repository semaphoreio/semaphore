defmodule Guard.Grpc.ExceptionLogTest do
  use Guard.RepoCase, async: false

  import Support.Wire, only: [string: 2]

  # A log handler: it runs in the process that logs, where that one would wait for a busy log
  def log(%{msg: {:string, text}}, %{config: test}) do
    send(test, {:logged, IO.chardata_to_string(text), Process.info(self(), :memory)})
  end

  def log(_event, _config), do: :ok

  test "a failed call is logged once, and holds little memory while it waits for the log" do
    :ok = :logger.add_handler(__MODULE__, __MODULE__, %{config: self(), level: :error})
    on_exit(fn -> :logger.remove_handler(__MODULE__) end)

    request = string(1, "not a uuid") <> string(2, "not a uuid")
    assert %{status: "2"} = Support.Wire.call("InternalApi.Guard.Guard/ResetPassword", request)

    assert [{"** (" <> text, {:memory, held}}] = logged("not a uuid")
    refute text =~ "\n    (guard "
    assert held < 100_000
  end

  defp logged(part) do
    receive do
      {:logged, text, memory} ->
        if text =~ part, do: [{text, memory} | logged(part)], else: logged(part)
    after
      0 -> []
    end
  end
end
