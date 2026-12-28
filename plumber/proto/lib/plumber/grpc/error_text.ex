defmodule Plumber.Grpc.ErrorText do
  @moduledoc """
  Sends the text of an error so that every client can read it.

  gRPC wants only `%` and what isn't printable ASCII to be encoded. The server library encodes
  spaces too, and older clients show the text as it arrives, for example `org_id%20is%20required`.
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

  def encode(text), do: URI.encode(text, &(&1 in ?\s..?~ and &1 != ?%))

  defp readable({commands, next}), do: {Enum.map(commands, &readable_command/1), next}

  defp readable_command({:trailers, headers}), do: {:trailers, readable_text(headers)}
  defp readable_command({:headers, code, headers}), do: {:headers, code, readable_text(headers)}

  defp readable_command({:response, code, headers, body}),
    do: {:response, code, readable_text(headers), body}

  defp readable_command(command), do: command

  defp readable_text(headers = %{@header => text}),
    do: %{headers | @header => text |> URI.decode() |> encode()}

  defp readable_text(headers), do: headers
end
