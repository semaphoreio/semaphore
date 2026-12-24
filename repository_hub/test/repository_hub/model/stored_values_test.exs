defmodule RepositoryHub.Model.StoredValuesTest do
  @moduledoc """
  Values that other services and people read as they are: a new deploy key, and the reasons
  why a repository is refused.
  """

  use RepositoryHub.Case, async: true

  alias RepositoryHub.Model.{DeployKeys, RepositoryQuery}

  test "a new deploy key is an RSA key of 4096 bits, without a comment" do
    {private_key, public_key} = DeployKeys.generate_private_public_key_pair()

    assert private_key =~
             ~r/\A-----BEGIN OPENSSH PRIVATE KEY-----\n[A-Za-z0-9+\/=\n]+-----END OPENSSH PRIVATE KEY-----\n\z/

    assert [_, encoded] = Regex.run(~r/\Assh-rsa ([A-Za-z0-9+\/=]+) ?\n\z/, public_key)

    assert <<7::32, "ssh-rsa", size::32, _exponent::binary-size(size), 513::32, 0, _modulus::binary-size(512)>> =
             Base.decode64!(encoded)

    assert "SHA256:" <> fingerprint = DeployKeys.fingerprint(%DeployKeys{public_key: public_key})
    assert byte_size(fingerprint) == 43

    refute File.exists?("ssh_key")
    refute File.exists?("ssh_key.pub")
  end

  test "the reasons are listed by the name of the field" do
    assert RepositoryQuery.insert(%{}) ==
             {:error, "integration_type can't be blank, project_id can't be blank, url can't be blank"}

    assert RepositoryQuery.insert(%{
             url: 1,
             project_id: 1,
             pipeline_file: String.duplicate("a", 256),
             integration_type: "git"
           }) ==
             {:error, "pipeline_file should be at most 255 character(s), project_id is invalid, url is invalid"}
  end
end
