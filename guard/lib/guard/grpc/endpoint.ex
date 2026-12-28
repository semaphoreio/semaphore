defmodule Guard.Grpc.Endpoint do
  @moduledoc """
  What runs around each call. Which servers there are depends on the environment, so they are
  given to the adapter when the application starts.
  """

  use GRPC.Endpoint

  intercept(Guard.Grpc.ExceptionLog)
end
