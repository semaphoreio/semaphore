defmodule Notifications.Models.NotificationTest do
  use Notifications.DataCase

  alias Notifications.Models.Notification, as: Model

  describe ".uuid?" do
    test "when id is not binary, it returns false" do
      assert Model.uuid?("abc") == false
      assert Model.uuid?("#{Ecto.UUID.generate()}-extra§") == false
    end

    test "when id is binary, it returns true" do
      assert Model.uuid?(Ecto.UUID.generate()) == true
    end
  end

  describe "inspect" do
    test "does not expose Slack or webhook endpoints" do
      slack = %{"endpoint" => "https://hooks.slack.com/services/T000/B000/slack-secret"}
      webhook = %{"endpoint" => "https://example.com/hook?token=webhook-secret"}
      spec = %{"rules" => [%{"notify" => %{"slack" => slack, "webhook" => webhook}}]}

      notification = %Model{name: "n", spec: spec}

      rule = %Notifications.Models.Rule{
        name: "r",
        slack: slack,
        webhook: webhook,
        notification: notification
      }

      for value <- [notification, rule] do
        output = inspect(value)

        assert output =~ "name: "
        refute output =~ "slack-secret"
        refute output =~ "webhook-secret"
      end
    end
  end
end
