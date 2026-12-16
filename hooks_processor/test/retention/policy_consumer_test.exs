defmodule HooksProcessor.Retention.PolicyConsumerTest do
  use ExUnit.Case

  alias HooksProcessor.Retention.PolicyConsumer
  alias InternalApi.Usage.OrganizationPolicyApply
  alias Support.RetentionFixtures, as: Fixtures

  setup do
    Fixtures.truncate()
    config = Application.fetch_env!(:hooks_processor, PolicyConsumer)
    on_exit(fn -> Application.put_env(:hooks_processor, PolicyConsumer, config) end)

    {:ok, %{org_id: UUID.uuid4()}}
  end

  defp message(org_id, days_ago) do
    cutoff = DateTime.utc_now() |> DateTime.add(-86_400 * days_ago, :second) |> DateTime.to_unix()

    OrganizationPolicyApply.encode(%OrganizationPolicyApply{
      org_id: org_id,
      cutoff_date: %Google.Protobuf.Timestamp{seconds: cutoff, nanos: 0}
    })
  end

  defp days_until(expires_at), do: NaiveDateTime.diff(expires_at, NaiveDateTime.utc_now(), :second) / 86_400

  test "marks the hooks older than the cutoff to expire a day after the grace period", ctx do
    Application.put_env(:hooks_processor, PolicyConsumer, grace_period_days: 30, batch_size: 100)
    old = Fixtures.insert_hook(ctx.org_id, days_ago: 401)
    recent = Fixtures.insert_hook(ctx.org_id, days_ago: 399)

    PolicyConsumer.handle_message(message(ctx.org_id, 400))

    assert_in_delta days_until(Fixtures.expires_at(old)), 31, 0.01
    assert Fixtures.expires_at(recent) == nil
  end

  test "uses the minimum grace period when a shorter one is configured", ctx do
    Application.put_env(:hooks_processor, PolicyConsumer, grace_period_days: 1, batch_size: 100)
    old = Fixtures.insert_hook(ctx.org_id, days_ago: 401)

    PolicyConsumer.handle_message(message(ctx.org_id, 400))

    assert_in_delta days_until(Fixtures.expires_at(old)), 8, 0.01
  end

  test "started as a supervised child, it applies a policy published to the exchange", ctx do
    Application.put_env(:hooks_processor, PolicyConsumer, grace_period_days: 30, batch_size: 100)
    old = Fixtures.insert_hook(ctx.org_id, days_ago: 401)

    start_supervised!(PolicyConsumer)

    Tackle.publish(message(ctx.org_id, 400), %{
      url: Application.get_env(:hooks_processor, :amqp_url),
      exchange: "usage_internal_api",
      routing_key: "usage.apply_organization_policy"
    })

    assert Test.Helpers.assert_finished_for_less_than(__MODULE__, :wait_until_marked, [old], 10_000)
  end

  def wait_until_marked(hook) do
    if Fixtures.expires_at(hook) do
      true
    else
      :timer.sleep(100)
      wait_until_marked(hook)
    end
  end

  test "rejects a message without a valid organization id", ctx do
    old = Fixtures.insert_hook(ctx.org_id, days_ago: 401)

    assert_raise ArgumentError, fn -> PolicyConsumer.handle_message(message("not-a-uuid", 400)) end

    assert Fixtures.expires_at(old) == nil
  end

  test "rejects a message without a cutoff date", ctx do
    old = Fixtures.insert_hook(ctx.org_id, days_ago: 401)
    message = OrganizationPolicyApply.encode(%OrganizationPolicyApply{org_id: ctx.org_id})

    assert_raise ArgumentError, fn -> PolicyConsumer.handle_message(message) end

    assert Fixtures.expires_at(old) == nil
  end
end
