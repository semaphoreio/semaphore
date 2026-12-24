defmodule RepositoryHub.Server.WebhookPayloadTest do
  @moduledoc """
  The check of a webhook's signature over a real connection: the whole webhook travels in the
  request, so its size and its bytes must not matter.
  """

  use RepositoryHub.ServerActionCase, async: false

  alias InternalApi.Repository.VerifyWebhookSignatureResponse
  alias RepositoryHub.RepositoryModelFactory

  # The same message as the generated one, with the payload as bytes: a sender may put
  # anything there.
  defmodule Request do
    @moduledoc false
    use Protobuf, syntax: :proto3

    field(:organization_id, 1, type: :string)
    field(:repository_id, 2, type: :string)
    field(:payload, 3, type: :bytes)
    field(:signature, 4, type: :string)
  end

  defmodule Service do
    @moduledoc false
    use GRPC.Service, name: "InternalApi.Repository.RepositoryService"

    rpc(:VerifyWebhookSignature, Request, VerifyWebhookSignatureResponse)
  end

  defmodule Stub do
    @moduledoc false
    use GRPC.Stub, service: Service
  end

  @secret "It's a Secret to Everybody"

  setup do
    {:ok, repository} = RepositoryModelFactory.create_repository()
    {:ok, channel} = GRPC.Stub.connect("localhost:50051")
    on_exit(fn -> GRPC.Stub.disconnect(channel) end)

    %{channel: channel, repository: repository}
  end

  for size <- [3_900_000, 4_100_000, 7_900_000, 8_000_000] do
    test "a webhook of #{size} bytes", context do
      payload = ~s({"ref":"refs/heads/é","data":") |> pad(unquote(size), ~s("}))
      assert byte_size(payload) == unquote(size)

      assert verify(context, payload, signature(payload)) == {:ok, true}
      assert verify(context, payload, signature(payload <> " ")) == {:ok, false}
    end
  end

  test "the header of a signature that doesn't match is refused, not an error", context do
    assert verify(context, "{}", "") == {:ok, false}
    assert verify(context, "{}", "sha256=") == {:ok, false}
    assert verify(context, "{}", "sha256=é") == {:ok, false}
  end

  test "a payload with every kind of character", context do
    payload = "\0 \t\r\n é ж 漢 😀 \u2028 %7B \\u0000"
    assert verify(context, payload, signature(payload)) == {:ok, true}
  end

  test "a payload that isn't valid UTF-8 is refused before the check", context do
    payload = ~s({"message":"caf\xE9 \xFF\xC3"})
    refute String.valid?(payload)

    assert {:error, %GRPC.RPCError{}} = verify(context, payload, signature(payload))
  end

  defp verify(%{channel: channel, repository: repository}, payload, signature) do
    request = %Request{
      organization_id: Ecto.UUID.generate(),
      repository_id: repository.id,
      payload: payload,
      signature: signature
    }

    with {:ok, response} <- Stub.verify_webhook_signature(channel, request, timeout: 10_000), do: {:ok, response.valid}
  end

  defp signature(payload) do
    "sha256=" <> (:crypto.mac(:hmac, :sha256, @secret, payload) |> Base.encode16(case: :lower))
  end

  defp pad(start, size, ending) do
    start <> String.duplicate("x", size - byte_size(start) - byte_size(ending)) <> ending
  end
end
