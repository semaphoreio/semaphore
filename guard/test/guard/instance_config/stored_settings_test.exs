defmodule Guard.InstanceConfig.StoredSettingsTest do
  @moduledoc """
  Settings are stored as encrypted JSON, so the text before the encryption has to stay readable
  for the versions before and after this one.
  """

  use Guard.RepoCase, async: false

  alias Guard.InstanceConfig.Models.Config
  alias Guard.InstanceConfig.Store

  @github %{
    app_id: "1",
    slug: "app",
    name: "App ž",
    client_id: "id",
    client_secret: " s/+\"\\ ",
    pem: "-----BEGIN\nEND-----\n",
    webhook_secret: "w",
    html_url: "https://example.com/a?b=c&d=e"
  }

  @github_json ~S({"name":"App ž","slug":"app","html_url":"https://example.com/a?b=c&d=e",) <>
                 ~S("client_id":"id","app_id":"1","client_secret":" s/+\"\\ ",) <>
                 ~S("webhook_secret":"w","pem":"-----BEGIN\nEND-----\n"})

  test "the stored text has all fields of an app" do
    for {name, config, json} <- [
          {"CONFIG_TYPE_GITHUB_APP", @github, @github_json},
          {"CONFIG_TYPE_BITBUCKET_APP", %{client_id: "a", client_secret: "b"},
           ~S({"client_id":"a","client_secret":"b"})},
          {"CONFIG_TYPE_GITLAB_APP", %{client_id: "a", client_secret: "b"},
           ~S({"client_id":"a","client_secret":"b"})}
        ] do
      {:ok, _} = %{name: name, config: config} |> Config.changeset() |> Store.set()
      assert {name, stored(name)} == {name, Jason.decode!(json)}
    end
  end

  test "a text stored in any order of fields, with fields of other versions, is read" do
    for json <- [@github_json, String.replace(@github_json, ~S("app_id"), ~S("other":1,"app_id"))] do
      insert("CONFIG_TYPE_GITHUB_APP", json)
      assert Store.get(:CONFIG_TYPE_GITHUB_APP).config |> Map.from_struct() == @github
    end
  end

  test "blank text isn't a value" do
    for blank <- ["", "  ", nil] do
      config = %{client_id: blank, client_secret: "b"}
      changeset = Config.changeset(%{name: "CONFIG_TYPE_BITBUCKET_APP", config: config})
      assert {blank, changeset.valid?} == {blank, false}
      assert changeset.errors[:config] == {"client_id can't be blank", []}
    end
  end

  defp insert(name, json) do
    {:ok, encrypted} = Guard.FakeEncryptor.encrypt(json, name, [])
    now = DateTime.utc_now() |> DateTime.truncate(:second)
    row = %Config{name: name, config_encrypted: encrypted, inserted_at: now, updated_at: now}
    {:ok, _} = Store.set(row)
  end

  defp stored(name) do
    row = Guard.InstanceConfigRepo.get!(Config, name)
    {:ok, json} = Guard.FakeEncryptor.decrypt(row.config_encrypted, name, [])
    Jason.decode!(json)
  end
end
