defmodule Support.SecretApis do
  @moduledoc """
  The same create, update and read through the four APIs that handle whole secrets. A content is
  a list of values, stored once as an environment variable and once as a file.
  """

  alias InternalApi.Secrethub, as: Internal
  alias Semaphore.ProjectSecrets.V1, as: PublicProject
  alias Semaphore.Secrets.V1beta, as: Public

  @apis [:internal, :internal_project, :public, :public_project]

  def all, do: @apis

  def table(api) when api in [:internal, :public], do: "secrets"
  def table(_api), do: "project_level_secrets"

  def content(module, values) do
    [env_var, file] = Enum.map([EnvVar, File], &Module.concat([module, Secret, &1]))

    struct(Module.concat([module, Secret, Data]),
      env_vars:
        values
        |> Enum.with_index()
        |> Enum.map(fn {v, i} -> struct(env_var, name: "V#{i}", value: v) end),
      files:
        values
        |> Enum.with_index()
        |> Enum.map(fn {v, i} -> struct(file, path: "/ž #{i}", content: v) end)
    )
  end

  def create(api, ctx, name, values)

  def create(:internal, ctx, name, values) do
    request = %Internal.CreateRequest{metadata: meta(ctx), secret: internal(ctx, name, values)}
    ctx.channel |> Internal.SecretService.Stub.create(request) |> internal_result()
  end

  def create(:internal_project, ctx, name, values) do
    request = %Internal.CreateRequest{
      metadata: meta(ctx),
      secret: internal_project(ctx, name, values)
    }

    ctx.channel |> Internal.SecretService.Stub.create(request) |> internal_result()
  end

  def create(:public, ctx, name, values) do
    secret = %Public.Secret{
      metadata: %Public.Secret.Metadata{name: name},
      data: content(Public, values)
    }

    ctx.channel |> Public.SecretsApi.Stub.create_secret(secret, headers(ctx)) |> public_result()
  end

  def create(:public_project, ctx, name, values) do
    ctx.channel
    |> PublicProject.ProjectSecretsApi.Stub.create_secret(
      public_project(ctx, name, values),
      headers(ctx)
    )
    |> public_result()
  end

  def update(api, ctx, id, name, values)

  def update(:internal, ctx, id, name, values) do
    secret = put_in(internal(ctx, name, values).metadata.id, id)
    request = %Internal.UpdateRequest{metadata: meta(ctx), secret: secret}
    ctx.channel |> Internal.SecretService.Stub.update(request) |> internal_result()
  end

  def update(:internal_project, ctx, id, name, values) do
    secret = put_in(internal_project(ctx, name, values).metadata.id, id)
    request = %Internal.UpdateRequest{metadata: meta(ctx), secret: secret}
    ctx.channel |> Internal.SecretService.Stub.update(request) |> internal_result()
  end

  def update(:public, ctx, id, name, values) do
    request = %Public.UpdateSecretRequest{
      secret_id_or_name: id,
      secret: %Public.Secret{
        metadata: %Public.Secret.Metadata{name: name},
        data: content(Public, values)
      }
    }

    ctx.channel |> Public.SecretsApi.Stub.update_secret(request, headers(ctx)) |> public_result()
  end

  def update(:public_project, ctx, id, name, values) do
    request = %PublicProject.UpdateSecretRequest{
      secret_id_or_name: id,
      project_id_or_name: ctx.project_id,
      secret: public_project(ctx, name, values)
    }

    ctx.channel
    |> PublicProject.ProjectSecretsApi.Stub.update_secret(request, headers(ctx))
    |> public_result()
  end

  def read(api, ctx, name)

  def read(:internal, ctx, name) do
    request = %Internal.DescribeRequest{metadata: meta(ctx), name: name}
    ctx.channel |> Internal.SecretService.Stub.describe(request) |> internal_result()
  end

  def read(:internal_project, ctx, name) do
    request = %Internal.DescribeRequest{
      metadata: meta(ctx),
      name: name,
      secret_level: :PROJECT,
      project_id: ctx.project_id
    }

    ctx.channel |> Internal.SecretService.Stub.describe(request) |> internal_result()
  end

  def read(:public, ctx, name) do
    request = %Public.GetSecretRequest{secret_id_or_name: name}
    ctx.channel |> Public.SecretsApi.Stub.get_secret(request, headers(ctx)) |> public_result()
  end

  def read(:public_project, ctx, name) do
    request = %PublicProject.GetSecretRequest{
      secret_id_or_name: name,
      project_id_or_name: ctx.project_id
    }

    ctx.channel
    |> PublicProject.ProjectSecretsApi.Stub.get_secret(request, headers(ctx))
    |> public_result()
  end

  def meta(ctx) do
    %Internal.RequestMeta{
      api_version: "v1alpha",
      kind: "Secret",
      req_id: "request",
      org_id: ctx.org_id,
      user_id: ctx.user_id
    }
  end

  def headers(ctx) do
    metadata = %{"x-semaphore-user-id" => ctx.user_id, "x-semaphore-org-id" => ctx.org_id}
    [metadata: metadata, timeout: 60_000]
  end

  def internal(_ctx, name, values) do
    %Internal.Secret{
      metadata: %Internal.Secret.Metadata{name: name},
      data: content(Internal, values)
    }
  end

  def internal_project(ctx, name, values) do
    %Internal.Secret{
      metadata: %Internal.Secret.Metadata{
        name: name,
        level: :PROJECT,
        org_id: ctx.org_id,
        created_by: ctx.user_id,
        updated_by: ctx.user_id
      },
      project_config: %Internal.Secret.ProjectConfig{project_id: ctx.project_id},
      data: content(Internal, values)
    }
  end

  def public_project(ctx, name, values) do
    %PublicProject.Secret{
      metadata: %PublicProject.Secret.Metadata{name: name, project_id_or_name: ctx.project_id},
      data: content(PublicProject, values)
    }
  end

  defp internal_result({:ok, %{metadata: %{status: %{code: :OK}}, secret: secret}}),
    do: {:ok, secret}

  defp internal_result({:ok, %{metadata: %{status: status}}}),
    do: {:error, status.code, status.message}

  defp internal_result({:error, error}), do: {:error, error.status, error.message}

  defp public_result({:ok, secret}), do: {:ok, secret}
  defp public_result({:error, error}), do: {:error, error.status, error.message}
end
