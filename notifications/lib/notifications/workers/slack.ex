defmodule Notifications.Workers.Slack do
  require Logger

  alias Notifications.Util.Endpoint

  def publish(request_id, nil, _, _) do
    Watchman.increment("notification.slack.skipped")

    Logger.info("#{request_id} Slack target has empty endpoint - skipping")

    :skipped
  end

  def publish(request_id, "", _, _) do
    Watchman.increment("notification.slack.skipped")

    Logger.info("#{request_id} Slack target has empty endpoint - skipping")

    :skipped
  end

  def publish(request_id, url, [], data), do: publish(request_id, url, nil, data)

  def publish(request_id, url, channels, data) when is_list(channels) do
    Enum.each(channels, fn channel -> publish(request_id, url, channel, data) end)
  end

  def publish(request_id, url, channel, data) do
    case Endpoint.check_destination(url) do
      :ok ->
        send_message(request_id, url, channel, data)

      {:error, reason} ->
        Logger.error("#{request_id} Slack message not sent: #{reason}")
        Watchman.increment("notification.slack.blocked")

        {:error, reason}
    end
  end

  defp send_message(request_id, url, channel, data) do
    body = Notifications.Workers.Slack.Message.construct(channel, data) |> Poison.encode!()
    headers = [{"Content-type", "application/json"}]

    Watchman.benchmark("notification.slack.duration", fn ->
      case HTTPoison.request(:post, url, body, headers, []) do
        {:ok, response} ->
          Logger.info(fn ->
            "#{request_id} Success with #{Endpoint.redact(url)} " <>
              "status=#{response.status_code} #{body}"
          end)

          Watchman.increment("notification.slack.success")

          {:ok, response}

        {:error, error} ->
          Logger.info(fn ->
            "#{request_id} Failure with #{Endpoint.redact(url)} " <>
              "error=#{inspect(error)} #{body}"
          end)

          Watchman.increment("notification.slack.failure")

          {:error, error}
      end
    end)
  end
end
