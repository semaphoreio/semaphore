defmodule Block.ListenerProxyClient do
  @moduledoc """
  Fetches configuration blobs from listener proxy
  """

  @timeout :timer.seconds(2)

  alias Plumber.Grpc.Connection
  alias Plumber.Proto
  alias InternalApi.Stethoscope.{GetBlobRequest, StethoscopeService}

  # The protocol of this service is not part of proto
  @compile {:no_warn_undefined, StethoscopeService.Stub}

  def get_cfg(key, wf_id) do
    request =
      Proto.new(
        GetBlobRequest,
        wf_id: wf_id,
        uri: "cfg://" <> key
      )

    {:ok, channel} = Connection.connect("localhost:22345")

    StethoscopeService.Stub.get_blob(channel, request, timeout: @timeout)
  end
end
