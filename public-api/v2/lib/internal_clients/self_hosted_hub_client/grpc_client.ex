defmodule InternalClients.SelfHostedHub.GrpcClient do
  @moduledoc """
  Module is used for making gRPC calls to Self-Hosted Hub service.
  """

  alias InternalClients.Common.GrpcConnection
  alias InternalApi.SelfHosted.SelfHostedAgents, as: SelfHostedHub
  alias PublicAPI.Util.{Log, Metrics, ToTuple}

  require Logger

  defp url(), do: Application.get_env(:public_api, :self_hosted_hub_grpc_endpoint)
  defp opts(), do: [{:timeout, Application.get_env(:public_api, :grpc_timeout)}]

  # Create

  def create({:ok, create_request}) do
    result =
      Wormhole.capture(__MODULE__, :create_, [create_request], stacktrace: true, skip_log: true)

    case result do
      {:ok, result} -> result
      {:error, reason} -> Log.internal_error(reason, "create")
    end
  end

  def create(error), do: error

  def create_(create_request) do
    GrpcConnection.with_channel!(url(), fn channel ->
      Metrics.benchmark("PipelinesAPI.self_hosted_hub_client.grpc_client", ["create"], fn ->
        channel
        |> SelfHostedHub.Stub.create(create_request, opts())
        |> process_response("create")
      end)
    end)
  end

  # Update

  def update({:ok, update_request}) do
    result =
      Wormhole.capture(__MODULE__, :update_, [update_request], stacktrace: true, skip_log: true)

    case result do
      {:ok, result} -> result
      {:error, reason} -> Log.internal_error(reason, "update")
    end
  end

  def update(error), do: error

  def update_(update_request) do
    GrpcConnection.with_channel!(url(), fn channel ->
      Metrics.benchmark("PipelinesAPI.self_hosted_hub_client.grpc_client", ["update"], fn ->
        channel
        |> SelfHostedHub.Stub.update(update_request, opts())
        |> process_response("update")
      end)
    end)
  end

  # Describe

  def describe({:ok, request}) do
    Wormhole.capture(__MODULE__, :describe_, [request], stacktrace: true, skip_log: true)
    |> case do
      {:ok, result} -> result
      {:error, reason} -> Log.internal_error(reason, "describe")
    end
  end

  def describe(error), do: error

  def describe_(request) do
    GrpcConnection.with_channel!(url(), fn channel ->
      Metrics.benchmark("PipelinesAPI.self_hosted_hub_client.grpc_client", ["describe"], fn ->
        channel
        |> SelfHostedHub.Stub.describe(request, opts())
        |> process_response("describe")
      end)
    end)
  end

  # Describe

  def describe_agent({:ok, request}) do
    result =
      Wormhole.capture(__MODULE__, :describe_agent_, [request], stacktrace: true, skip_log: true)

    case result do
      {:ok, result} -> result
      {:error, reason} -> Log.internal_error(reason, "describe_agent")
    end
  end

  def describe_agent(error), do: error

  def describe_agent_(request) do
    GrpcConnection.with_channel!(url(), fn channel ->
      Metrics.benchmark("PipelinesAPI.self_hosted_hub_client.grpc_client", ["describe"], fn ->
        channel
        |> SelfHostedHub.Stub.describe_agent(request, opts())
        |> process_response("describe_agent")
      end)
    end)
  end

  # List

  def list({:ok, request}) do
    result = Wormhole.capture(__MODULE__, :list_, [request], stacktrace: true, skip_log: true)

    case result do
      {:ok, result} -> result
      {:error, reason} -> Log.internal_error(reason, "list")
    end
  end

  def list(error), do: error

  def list_(request) do
    GrpcConnection.with_channel!(url(), fn channel ->
      Metrics.benchmark("PipelinesAPI.self_hosted_hub_client.grpc_client", ["list"], fn ->
        channel
        |> SelfHostedHub.Stub.list_keyset(request, opts())
        |> process_response("list")
      end)
    end)
  end

  # List agents

  def list_agents({:ok, request}) do
    result =
      Wormhole.capture(__MODULE__, :list_agents_, [request], stacktrace: true, skip_log: true)

    case result do
      {:ok, result} -> result
      {:error, reason} -> Log.internal_error(reason, "list")
    end
  end

  def list_agents(error), do: error

  def list_agents_(request) do
    GrpcConnection.with_channel!(url(), fn channel ->
      Metrics.benchmark("PipelinesAPI.self_hosted_hub_client.grpc_client", ["list_agents"], fn ->
        channel
        |> SelfHostedHub.Stub.list_agents(request, opts())
        |> process_response("list_agents")
      end)
    end)
  end

  # Delete

  def delete({:ok, request}) do
    result = Wormhole.capture(__MODULE__, :delete_, [request], stacktrace: true, skip_log: true)

    case result do
      {:ok, result} -> result
      {:error, reason} -> Log.internal_error(reason, "delete")
    end
  end

  def delete(error), do: error

  def delete_(request) do
    GrpcConnection.with_channel!(url(), fn channel ->
      Metrics.benchmark("PipelinesAPI.self_hosted_hub_client.grpc_client", ["delete"], fn ->
        channel
        |> SelfHostedHub.Stub.delete_agent_type(request, opts())
        |> process_response("delete")
      end)
    end)
  end

  # Disable all

  def disable_all({:ok, request}) do
    result =
      Wormhole.capture(__MODULE__, :disable_all_, [request], stacktrace: true, skip_log: true)

    case result do
      {:ok, result} -> result
      {:error, reason} -> Log.internal_error(reason, "delete")
    end
  end

  def disable_all(error), do: error

  def disable_all_(request) do
    GrpcConnection.with_channel!(url(), fn channel ->
      Metrics.benchmark("PipelinesAPI.self_hosted_hub_client.grpc_client", ["disable_all"], fn ->
        channel
        |> SelfHostedHub.Stub.disable_all_agents(request, opts())
        |> process_response("disable_all")
      end)
    end)
  end

  # Utility

  defp process_response({:ok, response}, _action), do: {:ok, response}

  defp process_response(
         {:error, _error = %GRPC.RPCError{message: message, status: status}},
         action
       ) do
    cond do
      # InvalidArgument, AlreadyExists, FailedPrecondition
      status in [3, 6, 9] ->
        ToTuple.user_error(message)

      # NotFound
      status == 5 ->
        ToTuple.not_found_error(message)

      true ->
        Log.internal_error(message, action, "SelfHostedHub")
    end
  end

  defp process_response({:error, error}, action) do
    Logger.error("Error on #{action}: #{inspect(error)}")
    error |> Log.internal_error(action, "SelfHostedHub")
  end

  defp process_response(error, action) do
    Logger.error("Error on #{action}: #{inspect(error)}")
    error |> Log.internal_error(action, "SelfHostedHub")
  end
end
