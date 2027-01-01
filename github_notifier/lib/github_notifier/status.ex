defmodule GithubNotifier.Status do
  alias GithubNotifier.StatusSender

  defmodule BusyError do
    @moduledoc """
    Raised when every failed status was refused only because another delivery
    for the same check is in flight. The message is redelivered, and the
    redelivery normally finds the status already delivered.
    """
    defexception [:message]
  end

  def create(nil, _request_id), do: nil

  # Every status in the list is attempted — the statuses are independent
  # GitHub contexts, so one failing must not starve the ones after it (the
  # pipeline-level status is last). Delivered ones dedupe on redelivery.
  def create(data, request_id) when is_list(data) do
    failures =
      data
      |> Enum.map(&deliver(&1, request_id))
      |> Enum.reject(&(&1 == :ok))

    keys = Enum.map_join(failures, ", ", fn {_, status_key} -> status_key end)

    cond do
      failures == [] ->
        :ok

      Enum.all?(failures, &match?({:busy, _}, &1)) ->
        raise BusyError,
              "Status delivery in progress elsewhere for #{length(failures)} of " <>
                "#{length(data)} statuses, retrying: #{keys}"

      true ->
        raise "Failed to deliver #{length(failures)} of #{length(data)} statuses: #{keys}"
    end
  end

  def create(data, request_id) do
    case deliver(data, request_id) do
      :ok ->
        :ok

      {:busy, status_key} ->
        raise BusyError,
              "Status delivery in progress elsewhere for #{data.state} status, retrying: #{status_key}"

      {:error, status_key} ->
        raise "Failed to deliver #{data.state} status for #{status_key}"
    end
  end

  defp deliver(nil, _request_id), do: :ok

  defp deliver(data, request_id) do
    status_key = "#{data.repository_id}/#{data.sha}/#{data.ppl_id}/#{data.context}"

    case StatusSender.send_status(status_key, data, request_id) do
      :ok -> :ok
      :busy -> {:busy, status_key}
      :error -> {:error, status_key}
    end
  end
end
