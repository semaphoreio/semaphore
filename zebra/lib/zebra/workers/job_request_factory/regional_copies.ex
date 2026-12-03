defmodule Zebra.Workers.JobRequestFactory.RegionalCopies do
  @moduledoc """
  The cache bucket and registry copies cachehub returns for organizations
  with copies in other regions. A job reads them to use the copy in the
  region it runs in.
  """

  @region ~r/\A[a-z]{2}(-[a-z]+)+-[0-9]+\z/
  @bucket ~r/\A[a-z0-9][a-z0-9.-]{1,61}[a-z0-9]\z/
  @registry_host ~r/\A[0-9]+\.dkr\.ecr\.([a-z0-9-]+)\.amazonaws\.com\z/

  @doc """
  The copies with a well-formed region other than `home` and all `fields`
  filled in, one per region, in the order given.
  """
  def valid(replicas, home, fields) do
    (replicas || [])
    |> Enum.filter(fn replica ->
      region?(replica.region) and replica.region != home and
        Enum.all?(fields, &filled?(Map.get(replica, &1)))
    end)
    |> Enum.uniq_by(& &1.region)
  end

  @doc "Whether the bucket name is one S3 allows, so it is safe in a `region=bucket` list."
  def bucket?(bucket) when is_binary(bucket), do: Regex.match?(@bucket, bucket)
  def bucket?(_bucket), do: false

  @doc "The region of a registry host, or nil."
  def registry_region(host) when is_binary(host) do
    case Regex.run(@registry_host, host) do
      [_, region] -> if region?(region), do: region
      _ -> nil
    end
  end

  def registry_region(_host), do: nil

  @doc "The suffix of a region's variables: `eu-central-1` gives `EU_CENTRAL_1`."
  def suffix(region), do: region |> String.upcase() |> String.replace("-", "_")

  defp region?(region) when is_binary(region), do: Regex.match?(@region, region)
  defp region?(_region), do: false

  defp filled?(value) when is_binary(value), do: String.trim(value) != ""
  defp filled?(_value), do: false
end
