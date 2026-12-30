defmodule RepositoryHub.Server.SentryInterceptorTest do
  use ExUnit.Case, async: false

  import Mock

  alias RepositoryHub.BuildStatusGuard
  alias RepositoryHub.Server.{Endpoint, SentryInterceptor}

  setup_with_mocks([
    {Sentry, [:passthrough],
     capture_message: fn message, opts ->
       send(:sentry_interceptor_test, {:captured, message, opts})
       :ignored
     end}
  ]) do
    Process.register(self(), :sentry_interceptor_test)
    :ok
  end

  test "the endpoint does not report a busy status delivery" do
    assert_raise GRPC.RPCError, BuildStatusGuard.busy_message(), fn ->
      call(GRPC.Status.unavailable(), BuildStatusGuard.busy_message())
    end

    refute_receive {:captured, _, _}, 200
  end

  test "the endpoint still reports other unavailable errors" do
    assert_raise GRPC.RPCError, "Status delivery guard is unavailable", fn ->
      call(GRPC.Status.unavailable(), "Status delivery guard is unavailable")
    end

    assert_receive {:captured, "Status delivery guard is unavailable", extra: %{status: "Unavailable"}}
  end

  # Runs the interceptor with the options the endpoint configures.
  defp call(status, message) do
    next = fn _request, _stream -> raise GRPC.RPCError, status: status, message: message end

    SentryInterceptor.call(%{}, nil, next, endpoint_opts())
  end

  defp endpoint_opts do
    {SentryInterceptor, opts} =
      :server_interceptors
      |> Endpoint.__meta__()
      |> Map.fetch!(RepositoryHub.Server)
      |> List.keyfind(SentryInterceptor, 0)

    opts
  end
end
