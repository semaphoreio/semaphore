defmodule Secrethub.KeyVault.CompatibilityTest do
  @moduledoc """
  The format in which other services encrypt values for this one, written and read here with
  nothing but Erlang. AES-256 in CBC mode, and its key and vector encrypted with RSA.
  """

  use ExUnit.Case

  alias InternalApi.Secrethub.{EncryptedData, Secret}
  alias Secrethub.KeyVault

  @keys_path "priv/secret_keys_in_tests"
  @key_id "1666780782"
  @other_key_id "1666780781"

  setup do
    Application.put_env(:secrethub, KeyVault, keys_path: @keys_path)
    on_exit(fn -> Application.put_env(:secrethub, KeyVault, nil) end)
  end

  test "values of another service are read" do
    for size <- [0, 1, 15, 16, 17, 100_000] do
      data = %Secret.Data{
        env_vars: [%Secret.EnvVar{name: "A", value: String.duplicate("ž", size)}],
        files: [%Secret.File{path: "/f", content: String.duplicate("x\n", size)}]
      }

      assert data |> encrypt() |> KeyVault.decrypt() == {:ok, data}
    end

    nothing = %Secret.Data{env_vars: [], files: []}
    assert nothing |> encrypt() |> KeyVault.decrypt() == {:ok, nothing}
  end

  test "values from here can be read by another service" do
    data = %Secret.Data{env_vars: [%Secret.EnvVar{name: "A", value: "1 ž\n"}], files: []}
    assert {:ok, encrypted} = KeyVault.encrypt(data, @key_id)
    assert encrypted.key_id == @key_id

    [vector, aes_key] =
      for text <- [encrypted.init_vector, encrypted.aes256_key] do
        text |> Base.url_decode64!() |> :public_key.decrypt_private(key("prv"))
      end

    payload = Base.decode64!(encrypted.payload)
    padded = :crypto.crypto_one_time(:aes_256_cbc, aes_key, vector, payload, false)
    text = binary_part(padded, 0, byte_size(padded) - :binary.last(padded))
    assert Secret.Data.decode(text) == data
  end

  test "the key that is given to other services is a public key they can use" do
    assert {:ok, {@key_id, text}} = KeyVault.current_key()
    entry = {:SubjectPublicKeyInfo, Base.decode64!(text), :not_encrypted}
    assert :public_key.pem_entry_decode(entry) == key("pub")
  end

  test "values for another key are always refused, with a text that has no part of them" do
    encrypted = encrypt(%Secret.Data{env_vars: [%Secret.EnvVar{name: "A", value: "1"}]})

    for _ <- 1..200 do
      assert {:error, error = %KeyVault.Error{kind: :decrypt_rsa, key_id: @other_key_id}} =
               KeyVault.decrypt(%EncryptedData{encrypted | key_id: @other_key_id})

      assert KeyVault.Error.external_message(error) ==
               "RSA decryption error: #{inspect(@other_key_id)}"
    end
  end

  test "a value that was changed is refused" do
    encrypted = encrypt(%Secret.Data{env_vars: [%Secret.EnvVar{name: "A", value: "1"}]})
    not_a_block = Base.encode64("1234567")

    for {changes, kind} <- [
          {[payload: "%"], :decode_base64},
          {[payload: ""], :decrypt_aes},
          {[payload: not_a_block], :decrypt_aes},
          {[init_vector: Base.url_encode64("short")], :decrypt_rsa},
          {[init_vector: ""], :decrypt_rsa},
          {[aes256_key: Base.url_encode64("short")], :decrypt_rsa}
        ] do
      assert {:error, %KeyVault.Error{kind: ^kind}} =
               encrypted |> struct!(changes) |> KeyVault.decrypt()
    end
  end

  defp encrypt(data) do
    text = Secret.Data.encode(data)
    padding = 16 - rem(byte_size(text), 16)
    text = text <> :binary.copy(<<padding>>, padding)
    [aes_key, vector] = [:crypto.strong_rand_bytes(32), :crypto.strong_rand_bytes(16)]
    payload = :crypto.crypto_one_time(:aes_256_cbc, aes_key, vector, text, true)

    [aes_key, vector] =
      for part <- [aes_key, vector] do
        part |> :public_key.encrypt_public(key("pub")) |> Base.url_encode64()
      end

    %EncryptedData{
      key_id: @key_id,
      aes256_key: aes_key,
      init_vector: vector,
      payload: Base.encode64(payload)
    }
  end

  defp key(type) do
    file = Path.join(@keys_path, "#{@key_id}.#{type}.pem")
    file |> File.read!() |> :public_key.pem_decode() |> hd() |> :public_key.pem_entry_decode()
  end
end
