defmodule PublicAPI.Handlers.DeploymentTargets.Util.EncryptTest do
  @moduledoc """
  What the owner of the private key gets out of an encrypted secret.
  """
  use ExUnit.Case, async: true

  alias InternalApi.Secrethub.Secret
  alias PublicAPI.Handlers.DeploymentTargets.Util.Encrypt

  setup_all do
    private_key = :public_key.generate_key({:rsa, 2048, 65_537})

    {:SubjectPublicKeyInfo, public_key, :not_encrypted} =
      :public_key.pem_entry_encode(
        :SubjectPublicKeyInfo,
        {:RSAPublicKey, elem(private_key, 2), elem(private_key, 3)}
      )

    {:ok, private_key: private_key, public_key: public_key}
  end

  @secrets [
    {"nothing", [], []},
    {"a small value", [%{name: "A", value: "b"}], []},
    {"an empty value", [%{name: "A", value: ""}], [%{path: "/tmp/x", content: ""}]},
    {"text in other scripts", [%{name: "Ime", value: "ćevapi 日本 😀"}], []},
    {"a large file", [],
     [%{path: "/tmp/x", content: Base.encode64(String.duplicate("x", 200_000))}]},
    {"one block exactly", [%{name: "A", value: String.duplicate("v", 9)}], []}
  ]

  for {name, env_vars, files} <- @secrets do
    @env_vars env_vars
    @files files
    test "#{name} comes out as it went in", ctx do
      {:ok, encrypted} =
        Encrypt.encrypt_data(%{env_vars: @env_vars, files: @files, url: "left out"}, key(ctx))

      assert encrypted.key_id == "7"
      secret = encrypted |> decrypt(ctx.private_key) |> Secret.Data.decode()

      assert Enum.map(secret.env_vars, &%{name: &1.name, value: &1.value}) == @env_vars
      assert Enum.map(secret.files, &%{path: &1.path, content: &1.content}) == @files
    end
  end

  test "a missing list counts as an empty one", ctx do
    {:ok, encrypted} = Encrypt.encrypt_data(%{}, key(ctx))
    assert decrypt(encrypted, ctx.private_key) == ""
  end

  test "the same secret is encrypted differently each time", ctx do
    secret = %{env_vars: [%{name: "A", value: "b"}]}
    {:ok, first} = Encrypt.encrypt_data(secret, key(ctx))
    {:ok, second} = Encrypt.encrypt_data(secret, key(ctx))

    assert Map.keys(first) |> Enum.sort() == [:aes256_key, :init_vector, :key_id, :payload]
    for field <- [:aes256_key, :init_vector, :payload], do: assert(first[field] != second[field])
  end

  test "an unusable key gives an error" do
    assert {:error, _} = Encrypt.encrypt_data(%{}, {:error, "no key"})
    assert {:error, {:internal, "internal error"}} = Encrypt.encrypt_data(%{}, :nothing)
  end

  defp key(ctx) do
    {:ok, public_key} = ExPublicKey.RSAPublicKey.decode_der(ctx.public_key)
    {:ok, {7, public_key}}
  end

  defp decrypt(encrypted, private_key) do
    aes256_key = decrypt_field(encrypted.aes256_key, private_key)
    init_vector = decrypt_field(encrypted.init_vector, private_key)
    payload = Base.decode64!(encrypted.payload)

    padded = :crypto.crypto_one_time(:aes_256_cbc, aes256_key, init_vector, payload, false)
    binary_part(padded, 0, byte_size(padded) - :binary.last(padded))
  end

  defp decrypt_field(value, private_key),
    do: value |> Base.url_decode64!() |> :public_key.decrypt_private(private_key)
end
