defmodule Secrethub.StoredDataTest do
  @moduledoc """
  What the service writes to the database, and that it reads rows of every age. Two versions
  share the tables during a rollout, so each has to read what the other one wrote.
  """

  use Secrethub.DataCase

  alias InternalApi.Secrethub, as: API
  alias Secrethub.{DeploymentTargets, ProjectSecrets}
  alias Support.{FakeServices, SecretApis}

  @org_id Ecto.UUID.generate()
  @user_id Ecto.UUID.generate()
  @project_id Ecto.UUID.generate()

  @checkout %API.CheckoutMetadata{
    job_id: "job",
    pipeline_id: "pipeline",
    workflow_id: "",
    hook_id: "hook ž",
    project_id: "project",
    user_id: "user"
  }

  @values [
    "plain",
    "ends with a line break\n",
    "\r\n two lines \n with spaces \t",
    "Žluťoučký kůň 日本 🚀",
    "quotes \" and \\ and </script> and \u2028",
    "null",
    "0",
    "\x01binary\x7f"
  ]

  setup do
    Cachex.clear(:auth_cache)
    FakeServices.enable_features(["secrets_exposed_content", "project_level_secrets"])
    FakeServices.stub_auth_user()

    {:ok, channel} = Support.Grpc.connect()
    {:ok, channel: channel, org_id: @org_id, user_id: @user_id, project_id: @project_id}
  end

  describe "a checkout" do
    test "of a secret of an organization is stored with six fields", ctx do
      {:ok, secret} = Support.Factories.Secret.create("aws", @org_id)
      assert {:ok, %{secrets: [_]}} = checkout_many(ctx, ["aws"])

      row = row("secrets", secret.id)

      assert row["used_by"] == %{
               "job_id" => "job",
               "pipeline_id" => "pipeline",
               "workflow_id" => "",
               "hook_id" => "hook ž",
               "project_id" => "project",
               "user_id" => "user"
             }

      assert NaiveDateTime.compare(row["updated_at"], secret.updated_at) == :eq

      assert {:ok, %{metadata: metadata}} = SecretApis.read(:internal, ctx, "aws")
      assert (System.os_time(:second) - metadata.checkout_at.seconds) in 0..10
      assert metadata.last_checkout == nil
    end

    test "of any other secret is stored with six fields, empty ones as null", ctx do
      project_secret = insert(ProjectSecrets.Secret, "one", %{project_id: @project_id})
      target_secret = insert(DeploymentTargets.Secret, "two", %{dt_id: @project_id})

      assert {:ok, %{secrets: secrets}} = checkout_many(ctx, ["one", "two"])
      assert Enum.map(secrets, & &1.metadata.name) == ["one", "two"]

      for secret <- secrets do
        checkout = secret.metadata.last_checkout
        assert Map.take(checkout, [:job_id, :hook_id]) == Map.take(@checkout, [:job_id, :hook_id])
        assert checkout.workflow_id == ""
      end

      for row <- [
            row("project_level_secrets", project_secret.id),
            row("deployment_target_secrets", target_secret.id)
          ] do
        assert row["used_by"] == %{
                 "job_id" => "job",
                 "pipeline_id" => "pipeline",
                 "workflow_id" => nil,
                 "hook_id" => "hook ž",
                 "project_id" => "project",
                 "user_id" => "user"
               }
      end
    end

    test "works for rows with no checkout, an empty one and a part of one", ctx do
      for {name, used_by} <- [{"a", nil}, {"b", %{}}, {"c", %{"job_id" => "j"}}] do
        {:ok, _} = Support.Factories.Secret.insert(name, @org_id, used_by: used_by)
        assert {:ok, _} = SecretApis.read(:internal, ctx, name)
      end

      assert {:ok, %{secrets: [_, _, _]}} = checkout_many(ctx, ["a", "b", "c"])
    end
  end

  describe "the content" do
    for api <- SecretApis.all() do
      test "is stored as text with two lists, #{api} API", ctx do
        table = SecretApis.table(unquote(api))
        assert {:ok, secret} = SecretApis.create(unquote(api), ctx, "n", @values)
        assert stored_content(table, secret.metadata.id) == json(@values)
        assert values(secret) == {@values, @values}

        values = Enum.reverse(@values)
        id = secret.metadata.id
        assert {:ok, secret} = SecretApis.update(unquote(api), ctx, id, "n", values)
        assert stored_content(table, id) == json(values)
        assert values(secret) == {values, values}
        assert {:ok, read} = SecretApis.read(unquote(api), ctx, "n")
        assert values(read) == {values, values}
      end
    end

    test "of older rows can be read, renamed and replaced", ctx do
      contents = [
        {"{}", {[], []}},
        {~s({"files":null,"env_vars":null}), {[], []}},
        {~s({"env_vars":[{"name":"A","value":"1"}]}), {["1"], []}},
        {~s({"files":[{"path":"/a","content":"1"}],"env_vars":[],"later":[1]}), {[], ["1"]}},
        {~s({"files":[{"content":null,"path":null}],"env_vars":[{"value":null}]}), {[""], [""]}}
      ]

      for {{content, expected}, i} <- Enum.with_index(contents) do
        name = "older/#{i}"
        {:ok, secret} = Support.Factories.Secret.insert(name, @org_id, content_encrypted: content)
        store("secrets", secret.id, content)

        assert {:ok, read} = SecretApis.read(:internal, ctx, name)
        assert values(read) == expected
        assert {:ok, read} = SecretApis.read(:public, ctx, name)
        assert values(read) == expected

        # A name that isn't valid any more stays allowed
        assert {:ok, _} =
                 SecretApis.update(:internal, ctx, secret.id, "older/renamed #{i}", ["x"])

        assert stored_content("secrets", secret.id) == json(["x"])
      end
    end

    test "of older rows of a project can be read", ctx do
      contents = [
        {~s({"files":[],"env_vars":[]}), {[], []}},
        {~s({"env_vars":[{"name":"A","value":"1"}],"files":[]}), {["1"], []}}
      ]

      for {{content, expected}, i} <- Enum.with_index(contents) do
        secret = insert(ProjectSecrets.Secret, "older.#{i}", %{project_id: @project_id})
        store("project_level_secrets", secret.id, content)

        for api <- [:internal_project, :public_project] do
          assert {:ok, read} = SecretApis.read(api, ctx, "older.#{i}")
          assert values(read) == expected
        end
      end
    end
  end

  describe "text without content" do
    @blank_value "env_vars value can't be blank"

    for api <- SecretApis.all(), {value, i} <- Enum.with_index(["", "  ", "\n", "\u00a0"]) do
      test "is refused as a value, #{api} API, #{i}", ctx do
        assert {:error, _status, message} =
                 SecretApis.create(unquote(api), ctx, "n", [unquote(value)])

        assert message =~ @blank_value
        assert message =~ "files content can't be blank"
      end
    end

    test "is kept in a description and in the list of projects", ctx do
      for description <- ["", "  ", " a \n"] do
        secret = SecretApis.internal(ctx, "n#{byte_size(description)}", ["x"])
        secret = put_in(secret.metadata.description, description)
        projects = ["", "  ", @project_id, " a "]

        secret = %{
          secret
          | org_config: %API.Secret.OrgConfig{projects_access: :ALLOWED, project_ids: projects}
        }

        request = %API.CreateRequest{metadata: SecretApis.meta(ctx), secret: secret}

        assert {:ok, %{secret: secret}} = API.SecretService.Stub.create(ctx.channel, request)
        assert secret.metadata.description == description
        stored = ["  ", @project_id, " a "]
        assert secret.org_config.project_ids == stored

        row = row("secrets", secret.metadata.id)
        assert row["description"] == description
        assert row["project_ids"] == stored
      end
    end
  end

  defp insert(schema, name, owner) do
    params = %{
      name: name,
      org_id: @org_id,
      created_by: @user_id,
      updated_by: @user_id,
      content: %{"env_vars" => [%{"name" => "A", "value" => "1"}], "files" => []}
    }

    schema |> struct() |> schema.changeset(Map.merge(params, owner)) |> Repo.insert!()
  end

  defp checkout_many(ctx, names) do
    request = %API.CheckoutManyRequest{
      metadata: SecretApis.meta(ctx),
      checkout_metadata: @checkout,
      names: names,
      project_id: @project_id,
      deployment_target_id: @project_id
    }

    API.SecretService.Stub.checkout_many(ctx.channel, request)
  end

  defp values(secret) do
    {Enum.map(secret.data.env_vars, & &1.value), Enum.map(secret.data.files, & &1.content)}
  end

  defp json(values) do
    values = Enum.with_index(values)

    %{
      "env_vars" => Enum.map(values, fn {v, i} -> %{"name" => "V#{i}", "value" => v} end),
      "files" => Enum.map(values, fn {v, i} -> %{"path" => "/ž #{i}", "content" => v} end)
    }
  end

  # The sidecar of the tests returns what it gets
  defp stored_content(table, id),
    do: table |> row(id) |> Map.fetch!("content_encrypted") |> Poison.decode!()

  defp row(table, id) do
    result = Repo.query!("SELECT * FROM #{table} WHERE id = $1", [Ecto.UUID.dump!(id)])
    result.columns |> Enum.zip(hd(result.rows)) |> Map.new()
  end

  defp store(table, id, content) do
    Repo.query!("UPDATE #{table} SET content_encrypted = $1 WHERE id = $2", [
      content,
      Ecto.UUID.dump!(id)
    ])
  end
end
