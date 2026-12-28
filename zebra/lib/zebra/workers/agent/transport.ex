defmodule Zebra.Workers.Agent.Transport do
  @moduledoc """
  `:gen_tcp` under another name, for the TLS connections to the machines.

  With `:gen_tcp` itself `:ssl.close/1` waits up to 5 seconds until the other side has closed too.
  The connection pool closes the connections to machines that may be gone, and all requests would
  wait with it.
  """

  defdelegate connect(address, port, options, timeout), to: :gen_tcp
  defdelegate controlling_process(socket, pid), to: :gen_tcp
  defdelegate send(socket, data), to: :gen_tcp
  defdelegate recv(socket, length, timeout), to: :gen_tcp
  defdelegate shutdown(socket, how), to: :gen_tcp
  defdelegate close(socket), to: :gen_tcp
  defdelegate setopts(socket, options), to: :inet
  defdelegate getopts(socket, options), to: :inet
  defdelegate getstat(socket, options), to: :inet
  defdelegate peername(socket), to: :inet
  defdelegate sockname(socket), to: :inet
  defdelegate port(socket), to: :inet
end
