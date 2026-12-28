defmodule Support.FakeServices.Endpoint do
  @moduledoc """
  Runs the fake services. They get the enums of a request as numbers, as front gets those of a
  reply.
  """

  @behaviour GRPC.Server.Interceptor

  alias GRPC.Server.Adapters.Cowboy

  # A listener has the name of its endpoint, so there is one endpoint for each port.
  for port <- [50_051, 50_052] do
    defmodule Module.concat(__MODULE__, "Port#{port}") do
      @moduledoc false
      def __meta__(:interceptors), do: [{Support.FakeServices.Endpoint, []}]
      def __meta__(:server_interceptors), do: %{}
    end
  end

  def start(services, port) do
    endpoint = Module.concat(__MODULE__, "Port#{port}")
    Cowboy.start(endpoint, GRPC.Server.servers_to_map(services), port, [])
  end

  @impl true
  def init(options), do: options

  @impl true
  def call(request, stream, next, _options),
    do: request |> Front.Grpc.Messages.enums_to_numbers() |> next.(stream)
end
