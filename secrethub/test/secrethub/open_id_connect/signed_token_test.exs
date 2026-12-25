defmodule Secrethub.OpenIDConnect.SignedTokenTest do
  @moduledoc """
  The exact header and claims of a token, and that the published keys check it. Other systems
  decide about access with them, so they don't depend on the version that signed the token.
  """

  use Secrethub.DataCase

  alias InternalApi.Secrethub.{ClaimConfig, GenerateOpenIDConnectTokenRequest}
  alias InternalApi.Secrethub.{SecretService, UpdateJWTConfigRequest}
  alias Secrethub.OpenIDConnect.{Key, KeyManager}
  alias Support.FakeServices

  @org_id Ecto.UUID.generate()
  @project_id Ecto.UUID.generate()
  @tags "https://aws.amazon.com/tags"

  @request %GenerateOpenIDConnectTokenRequest{
    org_id: @org_id,
    org_username: "org",
    expires_in: 3600,
    subject: "org:org:project:p:repo:web:ref_type:branch:ref:refs/heads/ž 日本",
    project_id: @project_id,
    project_name: "p",
    workflow_id: "w",
    pipeline_id: "ppl",
    job_id: "j",
    repository_name: "web:ž",
    user_id: "user/ø",
    git_ref: "refs/heads/ž 日本",
    git_ref_type: "branch",
    git_branch_name: "ž 日本 \"quoted\" </a>",
    job_type: "pipeline_job",
    repo_slug: "o/web",
    triggerer: "h:f-h:f"
  }

  setup do
    FakeServices.enable_features([])
    {:ok, channel} = Support.Grpc.connect()
    {:ok, channel: channel}
  end

  test "has these claims, empty ones too", %{channel: channel} do
    {header, claims} = token(channel, @request)
    assert header == %{"alg" => "RS256", "typ" => "JWT", "kid" => active_key().id}

    {times, claims} = Map.split(claims, ["iat", "nbf", "exp", "jti"])
    assert times["iat"] == times["nbf"]
    assert (System.os_time(:second) - times["iat"]) in 0..10
    assert (times["exp"] - times["iat"]) in 3600..3601
    assert is_binary(times["jti"]) and times["jti"] != ""

    assert claims == %{
             "org" => "org",
             "org_id" => @org_id,
             "prj" => "p",
             "prj_id" => @project_id,
             "wf_id" => "w",
             "ppl_id" => "ppl",
             "job_id" => "j",
             "repo" => "web:ž",
             "actor" => "user/ø",
             "tag" => "",
             "ref" => "refs/heads/ž 日本",
             "ref_type" => "branch",
             "branch" => "ž 日本 \"quoted\" </a>",
             "pr" => "",
             "sub" => "org:org:project:p:repo:web:ref_type:branch:ref:refs/heads/ž 日本",
             "sub127" => "org:#{@project_id}:webž:br:heads/ž 日本",
             "iss" => "https://org.localhost",
             "aud" => "https://org.localhost",
             "job_type" => "pipeline_job",
             "pr_branch" => "",
             "repo_slug" => "o/web",
             "trg" => "h:f-h:f"
           }
  end

  test "of an empty request has empty claims", %{channel: channel} do
    {_, claims} = token(channel, %GenerateOpenIDConnectTokenRequest{org_id: @org_id})

    assert (claims["exp"] - claims["iat"]) in 0..1
    assert claims["sub127"] == "::::"
    assert claims["iss"] == "https://.localhost"

    for claim <-
          ~w(org prj prj_id wf_id ppl_id job_id repo actor tag ref ref_type branch pr) ++
            ~w(sub job_type pr_branch repo_slug trg),
        do: assert(claims[claim] == "")
  end

  test "has the tags for AWS only with their feature", %{channel: channel} do
    FakeServices.enable_features(["open_id_connect_aws_tags"])
    {_, claims} = token(channel, @request)

    assert claims[@tags] == %{
             "principal_tags" => %{
               "prj_id" => [@project_id],
               "repo" => ["web:ž"],
               "branch" => ["ž 日本 \"quoted\" </a>"],
               "ref_type" => ["branch"],
               "job_type" => ["pipeline_job"],
               "pr_branch" => [""],
               "repo_slug" => ["o/web"],
               "trg" => ["h:f-h:f"],
               "tag" => [""]
             },
             "transitive_tag_keys" =>
               ~w(prj_id repo branch ref_type job_type pr_branch repo_slug trg tag)
           }
  end

  test "has only the claims that the organization chose", %{channel: channel} do
    FakeServices.enable_features(["open_id_connect_filter", "open_id_connect_aws_tags"])

    inactive =
      ~w(org org_id prj_id wf_id ppl_id job_id actor tag ref pr job_type pr_branch sub127 trg prj)

    claims = for name <- inactive, do: %ClaimConfig{name: name, is_active: false}
    # A claim that every token has can't be switched off
    claims = [%ClaimConfig{name: "aud", is_active: false} | claims]
    request = %UpdateJWTConfigRequest{org_id: @org_id, claims: claims}
    assert {:ok, _} = SecretService.Stub.update_jwt_config(channel, request)

    {_, claims} = token(channel, @request)

    assert claims |> Map.keys() |> Enum.sort() ==
             ["aud", "branch", "exp", @tags, "iat", "iss", "jti", "nbf"] ++
               ["ref_type", "repo", "repo_slug", "sub"]

    assert claims[@tags] == %{
             "principal_tags" => %{
               "branch" => ["ž 日本 \"quoted\" </a>"],
               "ref_type" => ["branch"],
               "repo" => ["web:ž"],
               "repo_slug" => ["o/web"]
             },
             "transitive_tag_keys" => ["branch", "ref_type", "repo", "repo_slug"]
           }
  end

  test "is signed with a key of either form, which has the same id" do
    path = Path.join(System.tmp_dir!(), "keys-#{System.unique_integer([:positive])}")
    File.mkdir_p!(path)
    on_exit(fn -> File.rm_rf!(path) end)

    key = :public_key.generate_key({:rsa, 2048, 65_537})
    rsa = :public_key.pem_entry_encode(:RSAPrivateKey, key)
    wrapped = :public_key.pem_entry_encode(:PrivateKeyInfo, key)
    File.write!(Path.join(path, "1.pem"), :public_key.pem_encode([rsa]))
    File.write!(Path.join(path, "2.pem"), :public_key.pem_encode([wrapped]))

    keys = for file <- ["1.pem", "2.pem"], do: Key.load(path, file)
    assert [%{id: id, public_key: public, key: private}, %{id: id, key: private}] = keys

    # The id is made from the modulus as it is published
    modulus = key |> elem(2) |> :binary.encode_unsigned() |> Base.url_encode64(padding: false)
    assert public == %{"e" => "AQAB", "kid" => id, "kty" => "RSA", "n" => modulus}
    assert id == :md5 |> :crypto.hash(modulus) |> Base.encode16(case: :lower)

    signer = Joken.Signer.create("RS256", private, %{"kid" => id})
    assert {:ok, token, _} = Joken.encode_and_sign(%{"a" => "ž"}, signer)
    assert {true, %{fields: %{"a" => "ž"}}, _} = JOSE.JWT.verify_strict(public, ["RS256"], token)
  end

  defp token(channel, request) do
    assert {:ok, %{token: token}} =
             SecretService.Stub.generate_open_id_connect_token(channel, request)

    [header, claims, signature] = String.split(token, ".")
    header = decode(header)

    # Checked with nothing but Erlang and the published key
    published = Enum.find(KeyManager.public_keys(:openid_keys), &(&1["kid"] == header["kid"]))
    [n, e] = for part <- ["n", "e"], do: published |> Map.fetch!(part) |> number()
    signed = token |> String.split(".") |> Enum.take(2) |> Enum.join(".")
    signature = Base.url_decode64!(signature, padding: false)
    assert :public_key.verify(signed, :sha256, signature, {:RSAPublicKey, n, e})

    {header, decode(claims)}
  end

  defp active_key, do: KeyManager.active_key(:openid_keys)
  defp decode(part), do: part |> Base.url_decode64!(padding: false) |> Poison.decode!()
  defp number(text), do: text |> Base.url_decode64!(padding: false) |> :binary.decode_unsigned()
end
