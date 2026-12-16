defmodule HooksProcessor.Retention.PolicyConsumer do
  @moduledoc """
  Applies an organization's retention policy to its hooks: the ones received
  before the policy cutoff are marked to expire after the grace period.
  """

  use Tackle.Consumer,
    url: Application.get_env(:hooks_processor, :amqp_url),
    exchange: "usage_internal_api",
    routing_key: "usage.apply_organization_policy",
    service: "hooks_processor-retention"

  require Logger

  alias HooksProcessor.Retention.Queries
  alias InternalApi.Usage.OrganizationPolicyApply

  @min_grace_period_days 7
  # zebra deletes a hook's jobs and builds when the grace period ends; a hook
  # that expired with them would still be in use on its first attempt.
  @days_after_jobs 1
  # Well under RabbitMQ's 30 minute delivery acknowledgement timeout.
  @marking_budget_ms 15 * 60 * 1_000

  def handle_message(message) do
    with {:ok, event} <- decode(message),
         {:ok, org_id} <- Ecto.UUID.cast(event.org_id),
         {:ok, cutoff} <- cutoff(event.cutoff_date) do
      {marked, unmarked} = Queries.mark_expiring(org_id, cutoff, expires_at(), config(:batch_size), @marking_budget_ms)

      Watchman.submit("retention.hooks_marked", marked, :count)
      Watchman.submit("retention.hooks_unmarked", unmarked, :count)
      Logger.info("[Retention] org_id=#{org_id} hooks marked=#{marked} unmarked=#{unmarked}")
    else
      _ -> raise ArgumentError, "invalid retention policy message"
    end
  end

  defp decode(message) do
    {:ok, OrganizationPolicyApply.decode(message)}
  rescue
    _ -> :error
  end

  defp cutoff(%{seconds: seconds}) when seconds > 0 do
    {:ok, seconds |> DateTime.from_unix!() |> DateTime.to_naive()}
  end

  defp cutoff(_), do: :error

  defp expires_at do
    days = max(config(:grace_period_days), @min_grace_period_days)
    NaiveDateTime.add(NaiveDateTime.utc_now(), (days + @days_after_jobs) * 86_400, :second)
  end

  defp config(key), do: Application.fetch_env!(:hooks_processor, __MODULE__) |> Keyword.fetch!(key)
end
