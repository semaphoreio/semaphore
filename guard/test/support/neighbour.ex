defmodule Support.Neighbour do
  @moduledoc """
  Another service, as bytes. It doesn't use the generated stubs, so a test pins what this
  service sends and how it reads an answer, whatever library versions it runs on.

  The function gets the method, such as `InternalApi.Okta.Okta/List`, and the bytes of the
  request. It returns `{:ok, bytes}` or `{:error, status, text}`.
  """

  import ExUnit.Callbacks, only: [on_exit: 1]

  @doc "Starts the service on a free port. It stops with the test. Returns its address."
  def start(fun) do
    ref = {__MODULE__, make_ref()}
    dispatch = :cowboy_router.compile([{:_, [{:_, __MODULE__, fun}]}])
    {:ok, _pid} = :cowboy.start_clear(ref, [port: 0], %{env: %{dispatch: dispatch}})
    on_exit(fn -> :cowboy.stop_listener(ref) end)

    "127.0.0.1:#{:ranch.get_port(ref)}"
  end

  @doc """
  Puts another service, a function or an address, behind one or more settings until the test
  ends.
  """
  def replace(settings, fun) when is_function(fun), do: replace(settings, start(fun))

  def replace(settings, endpoint) do
    for setting <- List.wrap(settings) do
      before = Application.fetch_env(:guard, setting)

      on_exit(fn ->
        case before do
          {:ok, value} -> Application.put_env(:guard, setting, value)
          :error -> Application.delete_env(:guard, setting)
        end
      end)

      Application.put_env(:guard, setting, endpoint)
    end
  end

  # A handler of cowboy
  def init(request, fun) do
    {:ok, <<0, size::32, message::binary-size(size)>>, request} =
      :cowboy_req.read_body(request, %{length: 64_000_000, period: 15_000})

    "/" <> method = :cowboy_req.path(request)
    answer = fun.(method, message)

    request = :cowboy_req.stream_reply(200, %{"content-type" => "application/grpc"}, request)

    trailers =
      case answer do
        {:ok, bytes} ->
          bytes = IO.iodata_to_binary(bytes)
          :cowboy_req.stream_body(<<0, byte_size(bytes)::32, bytes::binary>>, :nofin, request)
          %{"grpc-status" => "0"}

        {:error, status, text} ->
          %{"grpc-status" => "#{status}", "grpc-message" => text}
      end

    :cowboy_req.stream_trailers(trailers, request)
    {:ok, request, fun}
  end
end
