defmodule Auth.GrpcClient do
  require Logger

  def call(stub, endpoint, rpc, req, opts) do
    result = Wormhole.capture(fn -> do_call(stub, endpoint, rpc, req, opts) end)

    case result do
      {:ok, res} -> res
      {:error, err} -> {:error, err}
    end
  end

  defp do_call(stub, endpoint, rpc, req, opts) do
    case Auth.GrpcConnection.with_channel(endpoint, &{:ok, apply(stub, rpc, [&1, req, opts])}) do
      {:ok, result} ->
        result

      err ->
        Logger.error("GRCP endpoint #{endpoint} is unrechable #{inspect(err)}")
        {:error, :unrechable}
    end
  end
end
