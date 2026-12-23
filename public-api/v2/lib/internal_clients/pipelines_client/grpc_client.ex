defmodule InternalClients.Pipelines.GrpcClient do
  @moduledoc """
  Module is used for making gRPC calls to Pipelines service.
  """

  alias InternalClients.Common.GrpcConnection
  alias PublicAPI.Util.Metrics
  alias InternalApi.Plumber.PipelineService
  alias PublicAPI.Util.Log
  alias PublicAPI.Util.ResponseValidation, as: Resp

  defp url(), do: Application.get_env(:public_api, :pipeline_api_grpc_endpoint)
  defp opts(), do: [{:timeout, Application.get_env(:public_api, :grpc_timeout)}]

  defp timeout(), do: Application.get_env(:public_api, :grpc_timeout)

  # Describe

  def describe({:ok, describe_request}) do
    result =
      Wormhole.capture(__MODULE__, :describe_, [describe_request],
        timeout: timeout(),
        stacktrace: true
      )

    case result do
      {:ok, result} -> result
      {:error, reason} -> Log.internal_error(reason, "describe")
    end
  end

  def describe(error), do: error

  def describe_(describe_request) do
    GrpcConnection.with_channel!(url(), fn channel ->
      Metrics.benchmark("PublicAPI.ppl_client.grpc_client", ["describe"], fn ->
        channel
        |> PipelineService.Stub.describe(describe_request, opts())
        |> Resp.ok?("describe")
      end)
    end)
  end

  # Terminate

  def terminate({:ok, terminate_request}) do
    result =
      Wormhole.capture(__MODULE__, :terminate_, [terminate_request],
        timeout: timeout(),
        stacktrace: true
      )

    case result do
      {:ok, result} -> result
      {:error, reason} -> Log.internal_error(reason, "terminate")
    end
  end

  def terminate(error), do: error

  def terminate_(terminate_request) do
    GrpcConnection.with_channel!(url(), fn channel ->
      Metrics.benchmark("PublicAPI.ppl_client.grpc_client", ["terminate"], fn ->
        channel
        |> PipelineService.Stub.terminate(terminate_request, opts())
        |> Resp.ok?("terminate")
      end)
    end)
  end

  # List

  def list({:ok, list_request}) do
    result =
      Wormhole.capture(__MODULE__, :list_, [list_request], timeout: timeout(), stacktrace: true)

    case result do
      {:ok, result} -> result
      {:error, reason} -> Log.internal_error(reason, "list")
    end
  end

  def list(error), do: error

  def list_(list_request) do
    GrpcConnection.with_channel!(url(), fn channel ->
      Metrics.benchmark("PublicAPI.ppl_client.grpc_client", ["list"], fn ->
        channel
        |> PipelineService.Stub.list_keyset(list_request, opts())
        |> Resp.ok?("list")
      end)
    end)
  end

  # DescribeTopology

  def describe_topology({:ok, describe_topology_request}) do
    result =
      Wormhole.capture(
        __MODULE__,
        :describe_topology_,
        [describe_topology_request],
        timeout: timeout(),
        stacktrace: true
      )

    case result do
      {:ok, result} -> result
      {:error, reason} -> Log.internal_error(reason, "describe_topology")
    end
  end

  def describe_topology(error), do: error

  def describe_topology_(describe_topology_request) do
    GrpcConnection.with_channel!(url(), fn channel ->
      Metrics.benchmark("PublicAPI.ppl_client.grpc_client", ["describe_topology"], fn ->
        channel
        |> PipelineService.Stub.describe_topology(describe_topology_request, opts())
        |> Resp.ok?("describe_topology")
      end)
    end)
  end

  # PartialRebuild

  def partial_rebuild({:ok, partial_rebuild_request}) do
    Wormhole.capture(__MODULE__, :partial_rebuild_, [partial_rebuild_request],
      timeout: timeout(),
      stacktrace: true
    )
    |> case do
      {:ok, result} -> result
      {:error, reason} -> Log.internal_error(reason, "partial_rebuild")
    end
  end

  def partial_rebuild(error), do: error

  def partial_rebuild_(partial_rebuild_request) do
    GrpcConnection.with_channel!(url(), fn channel ->
      Metrics.benchmark("PublicAPI.ppl_client.grpc_client", ["partial_rebuild"], fn ->
        channel
        |> PipelineService.Stub.partial_rebuild(partial_rebuild_request, opts())
        |> Resp.ok?("partial_rebuild")
      end)
    end)
  end

  # Validate YAML

  def validate_yaml({:ok, validate_request}) do
    result =
      Wormhole.capture(__MODULE__, :validate_yaml_, [validate_request],
        timeout: timeout(),
        stacktrace: true,
        skip_log: true
      )

    case result do
      {:ok, result} -> result
      {:error, reason} -> Log.internal_error(reason, "validate_yaml")
    end
  end

  def validate_yaml(error), do: error

  def validate_yaml_(validate_request) do
    GrpcConnection.with_channel!(url(), fn channel ->
      Metrics.benchmark("PublicAPI.ppl_client.grpc_client", ["validate_yaml"], fn ->
        channel
        |> PipelineService.Stub.validate_yaml(validate_request, opts())
        |> Resp.ok?("validate_yaml")
      end)
    end)
  end

  # Version

  def version(version_request) do
    result = Wormhole.capture(__MODULE__, :version_, [version_request], stacktrace: true)

    case result do
      {:ok, result} -> result
      {:error, reason} -> Log.internal_error(reason, "version")
    end
  end

  def version_(version_request) do
    GrpcConnection.with_channel!(url(), fn channel ->
      channel
      |> PipelineService.Stub.version(version_request, opts())
      |> Resp.ok?("version")
    end)
  end
end
