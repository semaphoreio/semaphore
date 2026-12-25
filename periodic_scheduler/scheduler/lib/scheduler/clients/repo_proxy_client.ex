defmodule Scheduler.Clients.RepoProxyClient do
  @moduledoc """
  Calls RepoProxy API
  """

  alias LogTee, as: LT
  alias Scheduler.Grpc.Connection
  alias Scheduler.Utils.ProtoMessage
  alias Util.{Metrics, ToTuple}

  alias InternalApi.RepoProxy.{
    RepoProxyService,
    CreateRequest
  }

  defp url(), do: Application.get_env(:scheduler, :repo_proxy_api_grpc_endpoint)
  @opts [{:timeout, 15_500_000}]

  @doc """
  Entrypoint for create hook call from scheduler application.
  """
  def create(params) do
    result =
      Wormhole.capture(__MODULE__, :create_hook, [params],
        stacktrace: true,
        timeout: 16_000,
        ok_tuple: true
      )

    case result do
      {:ok, result} ->
        result |> Map.get(:workflow_id) |> ToTuple.ok()

      {:error, reason} ->
        reason
        |> LT.error("RepoProxy service responded to 'create' with:")
        |> ToTuple.error()
    end
  end

  def create_hook(params) do
    Metrics.benchmark("PeriodicSch.RepoProxyClient.create", fn ->
      request = ProtoMessage.build!(params, CreateRequest)

      Connection.with_channel!(url(), &RepoProxyService.Stub.create(&1, request, @opts))
    end)
  end
end
