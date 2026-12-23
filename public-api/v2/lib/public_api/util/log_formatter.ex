defmodule PublicAPI.Util.LogFormatter do
  @moduledoc """
  Log lines for Google Cloud, with an error report for each crash.

  LoggerJSON makes an error report only from a crash whose message is text. Newer Elixir
  versions pass on some crashes as reports, so they are turned into text first.
  """

  @behaviour LoggerJSON.Formatter

  alias LoggerJSON.Formatters.GoogleCloud

  @impl true
  def format(
        event = %{msg: {:report, report}, meta: %{crash_reason: _, report_cb: callback}},
        opts
      )
      when is_function(callback, 1) do
    {format, args} = callback.(report)
    GoogleCloud.format(%{event | msg: {:string, :io_lib.format(format, args)}}, opts)
  end

  def format(event, opts), do: GoogleCloud.format(event, opts)
end
