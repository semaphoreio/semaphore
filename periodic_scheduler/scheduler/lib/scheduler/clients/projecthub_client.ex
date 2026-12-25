defmodule Scheduler.Clients.ProjecthubClient do
  @moduledoc """
  Calls Project API (projecthub)
  """

  alias InternalApi.Projecthub, as: API
  alias Scheduler.Grpc.Connection

  def describe(project_id) do
    result =
      Wormhole.capture(__MODULE__, :do_describe, [project_id],
        stacktrace: true,
        timeout: 5_000,
        ok_tuple: true
      )

    case result do
      {:ok, result} ->
        {:ok, result}

      {:error, reason} ->
        LogTee.error(reason, "Projecthub service responded to 'describe' with:")
        {:error, reason}
    end
  end

  def do_describe(project_id) do
    grpc_call(%API.DescribeRequest{
      metadata: %API.RequestMeta{},
      id: project_id
    })
  end

  defp grpc_call(request) do
    stub_func = grpc_for_request(request)

    with {:ok, response} <- Connection.with_channel(endpoint(), &stub_func.(&1, request)) do
      parse_response(response.metadata.status, response)
    end
  end

  defp endpoint, do: Application.get_env(:scheduler, :projecthub_api_grpc_endpoint)

  defp grpc_for_request(%API.DescribeRequest{}),
    do: &API.ProjectService.Stub.describe/2

  defp parse_response(%{code: :OK}, response = %API.DescribeResponse{}) do
    {:ok, response.project}
  end

  defp parse_response(%{code: code, message: message}, _response) do
    %{code: code, message: message}
  end
end
