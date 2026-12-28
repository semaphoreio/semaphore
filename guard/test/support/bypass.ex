defmodule Bypass do
  @moduledoc """
  A local HTTP server for tests that answers with functions.

  It has the functions of the library with this name that our tests use, and it fails a test
  for the same reasons. The library itself only works with ranch 1.
  """

  @behaviour Plug

  import ExUnit.Callbacks, only: [on_exit: 2, start_supervised!: 2, stop_supervised!: 1]

  defstruct [:pid, :port]

  @doc "Starts a server on a free port. It stops with the test."
  def open do
    {:ok, pid} = Agent.start(fn -> %{routes: %{}, failures: []} end)
    on_exit(pid, fn -> verify!(pid) end)

    options = [ref: pid, port: 0, ip: {127, 0, 0, 1}]
    server = {Plug.Cowboy, scheme: :http, plug: {__MODULE__, pid}, options: options}
    start_supervised!(server, id: {__MODULE__, pid})

    %__MODULE__{pid: pid, port: :ranch.get_port(pid)}
  end

  @doc "Closes the port."
  def down(%__MODULE__{pid: pid}), do: stop_supervised!({__MODULE__, pid})

  @doc "Answers a route that may be called."
  def stub(bypass, method, path, fun), do: put_route(bypass, {method, path}, fun, false)

  @doc "Answers a route that must be called before the test ends."
  def expect(bypass, method, path, fun), do: put_route(bypass, {method, path}, fun, true)

  @impl true
  def init(pid), do: pid

  @impl true
  def call(conn, pid) do
    route = {conn.method, conn.request_path}

    case Agent.get(pid, & &1.routes[route]) do
      nil ->
        {method, path} = route
        error = %ExUnit.AssertionError{message: "Unexpected request: #{method} #{path}"}
        add_failure(pid, {:error, error, []})
        Plug.Conn.resp(conn, 500, "")

      %{fun: fun} ->
        Agent.update(pid, &put_in(&1.routes[route].called?, true))
        fun.(conn)
    end
  catch
    class, reason ->
      add_failure(pid, {class, reason, __STACKTRACE__})
      :erlang.raise(class, reason, __STACKTRACE__)
  end

  defp put_route(%__MODULE__{pid: pid}, route, fun, expected?) do
    entry = %{fun: fun, expected?: expected?, called?: false}
    Agent.update(pid, &put_in(&1.routes[route], entry))
  end

  defp add_failure(pid, failure) do
    Agent.update(pid, &%{&1 | failures: [failure | &1.failures]})
  end

  defp verify!(pid) do
    %{routes: routes, failures: failures} = Agent.get(pid, & &1)
    Agent.stop(pid)

    with [{class, reason, stacktrace} | _] <- Enum.reverse(failures) do
      :erlang.raise(class, reason, stacktrace)
    end

    for {{method, path}, %{expected?: true, called?: false}} <- routes do
      raise ExUnit.AssertionError, "No request arrived: #{method} #{path}"
    end
  end
end
