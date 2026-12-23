defmodule Audit.GrpcEncryptor do
  require Logger
  @behaviour Audit.Encryptor

  alias Audit.Grpc.Connection

  alias InternalApi.Encryptor.{
    Encryptor.Stub,
    EncryptRequest,
    DecryptRequest
  }

  @impl true
  def encrypt(raw, associated_data, opts) do
    Watchman.benchmark("audit.encryption", fn ->
      with {:ok, url} <- fetch_url(opts),
           request <- %EncryptRequest{raw: raw, associated_data: associated_data},
           {:ok, response} <-
             Connection.with_channel(url, &Stub.encrypt(&1, request, timeout: 5_000)) do
        {:ok, response.cypher}
      else
        e ->
          Watchman.increment("audit.encryption.failure")
          Logger.error("Failed to encrypt: #{inspect(e)}")
          {:error, e}
      end
    end)
  end

  @impl true
  def decrypt(cypher, associated_data, opts) do
    Watchman.benchmark("audit.decryption", fn ->
      with {:ok, url} <- fetch_url(opts),
           request <- %DecryptRequest{cypher: cypher, associated_data: associated_data},
           {:ok, response} <-
             Connection.with_channel(url, &Stub.decrypt(&1, request, timeout: 5_000)) do
        {:ok, response.raw}
      else
        e ->
          Watchman.increment("audit.decryption.failure")
          {:error, e}
      end
    end)
  end

  @spec fetch_url(Keyword.t()) :: {:ok, String.t()} | {:error, String.t()}
  defp fetch_url(opts) do
    opts
    |> Keyword.fetch(:url)
    |> case do
      :error -> {:error, "Missing :url option"}
      {:ok, url} when url == "" -> {:error, ":url cannot be empty"}
      other -> other
    end
  end
end
