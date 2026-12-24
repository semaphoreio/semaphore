defmodule Notifications.Util.StoredRulesTest do
  @moduledoc "What both APIs store, and how they answer with rules that were stored at any time."

  use Notifications.DataCase

  alias Notifications.Models.{Notification, Rule}
  alias Notifications.Util.Transforms

  alias InternalApi.Notifications, as: Internal
  alias Semaphore.Notifications.V1alpha, as: Public

  @org_id Ecto.UUID.generate()
  @user_id Ecto.UUID.generate()

  # A webhook only. The Slack target is empty in the notification, and missing in the rule.
  @notification ~S"""
                {"rules": [{"name": "r",
                 "filter": {"tags": ["v1"], "blocks": [], "states": [], "results": [],
                 "branches": ["", " a "], "projects": ["p"], "pipelines": []},
                 "notify": {"email": null,
                 "slack": {"status": "ACTIVE", "message": "", "channels": [], "endpoint": ""},
                 "webhook": {"action": "PUT", "secret": "s", "status": "INACTIVE", "retries": 3,
                 "timeout": 7, "endpoint": "https://example.com/h"}}}]}
                """
                |> String.replace("\n", "")

  @webhook ~S({"action": "PUT", "secret": "s", "status": "INACTIVE", "retries": 3, ) <>
             ~S("timeout": 7, "endpoint": "https://example.com/h"})

  setup do
    GrpcMock.stub(RBACMock, :list_user_permissions, fn _, _ ->
      %InternalApi.RBAC.ListUserPermissionsResponse{
        permissions: ["organization.notifications.manage", "organization.notifications.view"]
      }
    end)

    {:ok, channel} = GRPC.Stub.connect("localhost:50051")
    {:ok, channel: channel}
  end

  test "both APIs store the same, and read what the other one stored", %{channel: channel} do
    alias Internal.Notification.Rule, as: InternalRule
    alias Public.Notification.Spec

    metadata = %Internal.RequestMeta{org_id: @org_id, user_id: @user_id}
    headers = %{"x-semaphore-user-id" => @user_id, "x-semaphore-org-id" => @org_id}

    filter = [projects: ["p"], branches: ["", " a "], tags: ["v1"]]
    webhook = [endpoint: "https://example.com/h", timeout: 7, action: "PUT", retries: 3]
    webhook = webhook ++ [secret: "s", status: :INACTIVE]

    internal_rule = %InternalRule{
      name: "r",
      filter: struct!(InternalRule.Filter, filter),
      notify: %InternalRule.Notify{webhook: struct!(InternalRule.Notify.Webhook, webhook)}
    }

    public_rule = %Spec.Rule{
      name: "r",
      filter: struct!(Spec.Rule.Filter, filter),
      notify: %Spec.Rule.Notify{webhook: struct!(Spec.Rule.Notify.Webhook, webhook)}
    }

    {:ok, %{notification: created}} =
      Internal.NotificationsApi.Stub.create(channel, %Internal.CreateRequest{
        metadata: metadata,
        notification: %Internal.Notification{name: "internal", rules: [internal_rule]}
      })

    {:ok, public} =
      Public.NotificationsApi.Stub.create_notification(
        channel,
        %Public.Notification{
          metadata: %Public.Notification.Metadata{name: "public"},
          spec: %Spec{rules: [public_rule]}
        },
        metadata: headers
      )

    columns = "n.spec::text, r.slack::text, r.email::text, r.webhook::text"
    join = "notifications n join rules r on r.notification_id = n.id"

    assert Repo.query!("select #{columns} from #{join}").rows ==
             List.duplicate([@notification, nil, nil, @webhook], 2)

    # The targets that aren't there come back empty
    assert [%{notify: %{webhook: webhook, slack: %{endpoint: ""}, email: %{cc: []}}}] =
             created.rules

    assert %{timeout: 7, retries: 3, secret: "s", status: :INACTIVE} = webhook

    {:ok, list} =
      Public.NotificationsApi.Stub.list_notifications(
        channel,
        %Public.ListNotificationsRequest{},
        metadata: headers
      )

    assert [read, ^public] = list.notifications
    assert read.spec == public.spec

    {:ok, list} =
      Internal.NotificationsApi.Stub.list(channel, %Internal.ListRequest{metadata: metadata})

    assert [%{rules: rules}, %{rules: rules}] = list.notifications
    assert rules == created.rules
  end

  describe "a stored notification" do
    for {name, notify, public, internal} <- [
          {"without a webhook",
           %{
             "slack" => %{"endpoint" => "e", "channels" => ["c"]},
             "email" => %{"cc" => ["x"]}
           }, "ChcKAXISAwoBcBoNEgYKAWUSAWMaAxIBeA==", "CgFyEgMKAXAaDQoGCgFlEgFjEgMSAXg="},
          {"with null for each target", %{"slack" => nil, "email" => nil, "webhook" => nil},
           "ChAKAXISAwoBcBoGEgAaACIA", "CgFyEgMKAXAaBgoAEgAaAA=="},
          {"with null for texts and lists",
           %{"slack" => %{"endpoint" => nil, "channels" => nil, "message" => nil}},
           "CgwKAXISAwoBcBoCEgA=", "CgFyEgMKAXAaAgoA"},
          {"with a key that is gone", %{"slack" => %{"endpoint" => "e", "gone" => 4}},
           "Cg8KAXISAwoBcBoFEgMKAWU=", "CgFyEgMKAXAaBQoDCgFl"},
          {"with the status in small letters",
           %{
             "slack" => %{"status" => "inactive"},
             "webhook" => %{"status" => "Active"},
             "email" => %{"status" => "INACTIVE"}
           }, "ChQKAXISAwoBcBoKEgIgARoCKAEiAA==", "CgFyEgMKAXAaCgoCIAESAigBGgA="},
          {"with a number for the status",
           %{
             "slack" => %{"status" => 1},
             "webhook" => %{"status" => 0},
             "email" => %{"status" => 1}
           }, "ChQKAXISAwoBcBoKEgIgARoCKAEiAA==", "CgFyEgMKAXAaCgoCIAESAigBGgA="}
        ] do
      test name do
        rule = %{
          "name" => "r",
          "filter" => %{"projects" => ["p"], "gone" => []},
          "notify" => unquote(Macro.escape(notify))
        }

        assert public(%{"rules" => [rule], "gone" => 1}) == unquote(public)
        assert internal([rule]) == [unquote(internal)]
      end
    end

    test "with a value of the wrong type is an error" do
      for notify <- [
            %{"slack" => %{"status" => "OTHER"}},
            %{"slack" => %{"endpoint" => 5}},
            %{"slack" => %{"channels" => "c"}},
            %{"webhook" => %{"timeout" => "5"}},
            nil
          ] do
        rule = %{"name" => "r", "filter" => %{}, "notify" => notify}

        assert_raise_any(fn -> public(%{"rules" => [rule]}) end)
        assert_raise_any(fn -> internal([rule]) end)
      end
    end

    test "with states and results, without rules, and without a creator" do
      filter = %{"states" => ["FINISHED", "STARTED"], "results" => ["passed"]}
      rule = %{"name" => "r", "filter" => filter, "notify" => %{}}

      assert public(%{"rules" => [rule]}) == "ChMKAXISDCoCAQAyBnBhc3NlZBoA"
      assert internal([rule]) == ["CgFyEgcqAgEAMgEAGgA="]
      assert public(%{"rules" => nil}) == ""
      assert public(%{"rules" => [%{"name" => "r"}]}) == "CgMKAXI="

      {:ok, stored} =
        Repo.insert(%Notification{org_id: @org_id, name: "legacy", spec: %{"rules" => []}})

      answer = Notifications.Api.PublicApi.Serialization.serialize(stored)
      answer = answer |> Public.Notification.encode() |> Public.Notification.decode()
      assert %{metadata: %{name: "legacy", creator_id: ""}, spec: %{rules: []}} = answer
    end
  end

  test "the targets of a rule are read for sending" do
    slack = Rule.decode_slack(%{"endpoint" => "e", "channels" => ["c"], "status" => "INACTIVE"})
    assert %{endpoint: "e", channels: ["c"], message: ""} = slack
    assert %{endpoint: "", channels: []} = Rule.decode_slack(%{})

    # Rules from before secrets
    stored = %{"endpoint" => "e", "timeout" => 5, "action" => "PUT", "status" => "ACTIVE"}

    assert %{endpoint: "e", timeout: 5, action: "PUT", retries: 0, secret: ""} =
             Rule.decode_webhook(stored)

    assert %{cc: ["a"], bcc: [], subject: ""} =
             Rule.decode_email(%{"cc" => ["a"], "bcc" => nil, "subject" => nil})

    assert_raise_any(fn -> Rule.decode_slack(%{"status" => "inactive"}) end)
  end

  defp public(stored),
    do: stored |> Transforms.decode_spec(Public.Notification.Spec) |> encode()

  defp internal(rules),
    do: rules |> Transforms.decode_spec(Internal.Notification.Rule) |> Enum.map(&encode/1)

  defp encode(message = %module{}), do: message |> module.encode() |> Base.encode64()

  defp assert_raise_any(function) do
    result =
      try do
        {:ok, function.()}
      rescue
        _ -> :raised
      end

    assert result == :raised
  end
end
