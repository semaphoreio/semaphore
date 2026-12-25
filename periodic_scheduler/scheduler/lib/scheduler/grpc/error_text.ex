defmodule Scheduler.Grpc.ErrorText do
  @moduledoc """
  Sends the text of an error so that every client can read it.

  The server library encodes spaces and all letters outside of ASCII, but older clients show the
  text as it arrives: `name%20'%C5%BDut'%20has%20already%20been%20taken`. HTTP/2 can carry both,
  so only `%` and control characters are encoded. Newer clients decode the text.
  """

  @behaviour :cowboy_stream

  @header "grpc-message"

  @impl true
  def init(id, request, opts), do: id |> :cowboy_stream.init(request, opts) |> readable()

  @impl true
  def data(id, fin, data, next), do: id |> :cowboy_stream.data(fin, data, next) |> readable()

  @impl true
  def info(id, info, next), do: id |> :cowboy_stream.info(info, next) |> readable()

  @impl true
  defdelegate terminate(id, reason, next), to: :cowboy_stream

  @impl true
  defdelegate early_error(id, reason, request, response, opts), to: :cowboy_stream

  @doc "Makes the text readable in what a stream handler returned."
  def readable({commands, next}), do: {Enum.map(commands, &readable_command/1), next}

  defp readable_command({:trailers, headers}), do: {:trailers, readable_text(headers)}
  defp readable_command({:headers, code, headers}), do: {:headers, code, readable_text(headers)}

  defp readable_command({:response, code, headers, body}),
    do: {:response, code, readable_text(headers), body}

  defp readable_command(command), do: command

  defp readable_text(headers = %{@header => text}),
    do: %{headers | @header => text |> URI.decode() |> URI.encode(&as_it_is?/1)}

  defp readable_text(headers), do: headers

  defp as_it_is?(byte), do: byte == ?\t or (byte >= ?\s and byte not in [?%, 127])
end
