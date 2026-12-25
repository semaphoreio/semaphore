defmodule Notifications.Util.TransformsTest do
  use ExUnit.Case, async: true

  alias Notifications.Util.Transforms
  alias Semaphore.Notifications.V1alpha.Notification.Spec

  defp stored_spec(notify) do
    %Spec{
      rules: [
        %Spec.Rule{
          name: "r",
          filter: %Spec.Rule.Filter{projects: ["p"]},
          notify: struct!(Spec.Rule.Notify, notify)
        }
      ]
    }
    |> Transforms.encode_spec()
  end

  test "a rule with only a webhook decodes for the public API" do
    spec =
      stored_spec(webhook: %Spec.Rule.Notify.Webhook{endpoint: "https://example.com/hook"})

    rule = hd(Transforms.decode_spec(spec, Spec).rules)

    assert rule.notify.webhook.endpoint == "https://example.com/hook"
  end

  test "a rule with only Slack decodes for the public API" do
    spec = stored_spec(slack: %Spec.Rule.Notify.Slack{endpoint: "https://hooks.slack.com/x"})

    rule = hd(Transforms.decode_spec(spec, Spec).rules)

    assert rule.notify.slack.endpoint == "https://hooks.slack.com/x"
  end

  test "a rule with only a webhook decodes for the internal API" do
    spec =
      stored_spec(webhook: %Spec.Rule.Notify.Webhook{endpoint: "https://example.com/hook"})

    rule = hd(Transforms.decode_spec(spec["rules"], InternalApi.Notifications.Notification.Rule))

    assert rule.notify.webhook.endpoint == "https://example.com/hook"
  end
end
