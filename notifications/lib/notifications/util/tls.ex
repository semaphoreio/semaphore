defmodule Notifications.Util.Tls do
  @moduledoc """
  TLS options for requests to addresses that users choose.

  hackney takes either its own options or the given ones, so these are its own, with the check of
  the certificate, and two changes that keep servers of any age reachable.
  """

  defmodule Transport do
    @moduledoc """
    `:gen_tcp` under another name.

    With `:gen_tcp` itself `:ssl.close/1` waits up to 5 seconds until the other side has closed
    too. The connection pool closes connections, and all requests would wait with it.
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

  # Not in the defaults of Erlang since version 27
  @cbc_ciphers [:aes_128_cbc, :aes_256_cbc]
  @key_exchanges [:ecdhe_ecdsa, :ecdhe_rsa, :ecdh_ecdsa, :ecdh_rsa, :dhe_rsa, :dhe_dss]

  @doc "The options of `HTTPoison.request/5` for this address"
  def request_options(url = "https://" <> _) do
    host = url |> URI.parse() |> Map.fetch!(:host) |> String.to_charlist()

    changes = [
      cb_info: {Transport, :tcp, :tcp_closed, :tcp_error, :tcp_passive},
      ciphers: ciphers()
    ]

    [ssl: :hackney_connection.merge_ssl_opts(host, changes)]
  end

  def request_options(_url), do: []

  defp ciphers do
    cbc =
      Enum.filter(:ssl.cipher_suites(:all, :"tlsv1.2"), fn suite ->
        suite.cipher in @cbc_ciphers and suite.key_exchange in @key_exchanges
      end)

    # The default of 1.3 has the ones for 1.2 too
    Enum.uniq(:ssl.cipher_suites(:default, :"tlsv1.3") ++ cbc)
  end
end
