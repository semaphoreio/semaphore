defmodule Notifications.Util.Transforms do
  alias Notifications.Util.ProtoStruct

  def decode_spec(spec, Semaphore.Notifications.V1alpha.Notification.Spec) do
    status = %{
      Semaphore.Notifications.V1alpha.Notification.Spec.Rule.Notify.Status =>
        &__MODULE__.public_n_to_atom/2
    }

    transformations =
      Map.merge(status, %{
        Semaphore.Notifications.V1alpha.Notification.Spec.Rule.Notify.Email =>
          &__MODULE__.public_nil_to_email/2,
        Semaphore.Notifications.V1alpha.Notification.Spec.Rule.Notify.Slack =>
          empty_if_nil(
            Semaphore.Notifications.V1alpha.Notification.Spec.Rule.Notify.Slack,
            status
          ),
        Semaphore.Notifications.V1alpha.Notification.Spec.Rule.Notify.Webhook =>
          empty_if_nil(
            Semaphore.Notifications.V1alpha.Notification.Spec.Rule.Notify.Webhook,
            status
          )
      })

    ProtoStruct.build!(Semaphore.Notifications.V1alpha.Notification.Spec, spec, transformations)
  end

  def decode_spec(rules, InternalApi.Notifications.Notification.Rule) do
    status = %{
      InternalApi.Notifications.Notification.Rule.Notify.Status => &__MODULE__.private_n_to_atom/2
    }

    transformations =
      Map.merge(status, %{
        InternalApi.Notifications.Notification.Rule.Notify.Email =>
          &__MODULE__.private_nil_to_email/2,
        InternalApi.Notifications.Notification.Rule.Notify.Slack =>
          empty_if_nil(InternalApi.Notifications.Notification.Rule.Notify.Slack, status),
        InternalApi.Notifications.Notification.Rule.Notify.Webhook =>
          empty_if_nil(InternalApi.Notifications.Notification.Rule.Notify.Webhook, status),
        InternalApi.Notifications.Notification.Rule.Filter.Results =>
          &__MODULE__.private_n_to_atom/2
      })

    Enum.map(rules, fn rule ->
      ProtoStruct.build!(InternalApi.Notifications.Notification.Rule, rule, transformations)
    end)
  end

  def encode_spec(spec = %Semaphore.Notifications.V1alpha.Notification.Spec{}) do
    tf = %{
      Semaphore.Notifications.V1alpha.Notification.Spec.Rule.Notify.Status =>
        {__MODULE__, :atom_to_string},
      Semaphore.Notifications.V1alpha.Notification.Spec.Rule.Filter.State =>
        {__MODULE__, :refuse_state}
    }

    rules =
      Enum.map(
        spec.rules,
        &fill_targets(
          &1,
          Semaphore.Notifications.V1alpha.Notification.Spec.Rule.Notify.Slack,
          Semaphore.Notifications.V1alpha.Notification.Spec.Rule.Notify.Webhook
        )
      )

    Util.Proto.to_map!(%{spec | rules: rules}, string_keys: true, transformations: tf)
  end

  def encode_spec(%{rules: rules}) do
    tf = %{
      InternalApi.Notifications.Notification.Rule.Notify.Status => {__MODULE__, :atom_to_string},
      InternalApi.Notifications.Notification.Rule.Filter.State => {__MODULE__, :refuse_state}
    }

    %{
      rules:
        Enum.map(rules, fn rule ->
          rule
          |> fill_targets(
            InternalApi.Notifications.Notification.Rule.Notify.Slack,
            InternalApi.Notifications.Notification.Rule.Notify.Webhook
          )
          |> Util.Proto.to_map!(string_keys: true, transformations: tf)
        end)
    }
  end

  defp fill_targets(rule = %{notify: nil}, _slack, _webhook), do: rule

  defp fill_targets(rule, slack, webhook) do
    notify = %{
      rule.notify
      | slack: rule.notify.slack || struct!(slack),
        webhook: rule.notify.webhook || struct!(webhook)
    }

    %{rule | notify: notify}
  end

  def encode_notify(notify = %InternalApi.Notifications.Notification.Rule.Notify{}) do
    %{
      slack: internal_encode_proto(notify.slack),
      email: internal_encode_proto(notify.email),
      webhook: internal_encode_proto(notify.webhook)
    }
  end

  def encode_notify(notify = %Semaphore.Notifications.V1alpha.Notification.Spec.Rule.Notify{}) do
    %{
      slack: public_encode_proto(notify.slack),
      email: public_encode_proto(notify.email),
      webhook: public_encode_proto(notify.webhook)
    }
  end

  def public_encode_proto(nil), do: nil

  def public_encode_proto(proto) do
    tf = %{
      Semaphore.Notifications.V1alpha.Notification.Spec.Rule.Notify.Status =>
        {__MODULE__, :atom_to_string}
    }

    Util.Proto.to_map!(proto, string_keys: true, transformations: tf)
  end

  def internal_encode_proto(nil), do: nil

  def internal_encode_proto(proto) do
    tf = %{
      InternalApi.Notifications.Notification.Rule.Notify.Status => {__MODULE__, :atom_to_string}
    }

    Util.Proto.to_map!(proto, string_keys: true, transformations: tf)
  end

  defp empty_if_nil(module, transformations) do
    fn
      _, nil ->
        struct!(module)

      _, value ->
        ProtoStruct.build!(module, value, transformations)
    end
  end

  # Rules can't be limited to states, so none are stored
  def refuse_state(_name, value), do: raise(ArgumentError, "state #{inspect(value)} in a rule")

  def atom_to_string(_name, value) do
    value |> Atom.to_string()
  end

  # for public_api

  def public_nil_to_email(_, nil),
    do: %Semaphore.Notifications.V1alpha.Notification.Spec.Rule.Notify.Email{}

  def public_nil_to_email(_, value) do
    transformations = %{
      Semaphore.Notifications.V1alpha.Notification.Spec.Rule.Notify.Status =>
        &__MODULE__.public_n_to_atom/2
    }

    ProtoStruct.build!(
      Semaphore.Notifications.V1alpha.Notification.Spec.Rule.Notify.Email,
      value,
      transformations
    )
  end

  def public_n_to_atom(_field_name, string) when is_binary(string),
    do: string |> String.upcase() |> String.to_atom()

  def public_n_to_atom(_field_name, key) when is_integer(key),
    do: Semaphore.Notifications.V1alpha.Notification.Spec.Rule.Notify.Status.value(key)

  # transform functions for internal_api
  def private_nil_to_email(_, nil),
    do: %InternalApi.Notifications.Notification.Rule.Notify.Email{}

  def private_nil_to_email(_, value) do
    transformations = %{
      InternalApi.Notifications.Notification.Rule.Notify.Status => &__MODULE__.private_n_to_atom/2
    }

    ProtoStruct.build!(
      InternalApi.Notifications.Notification.Rule.Notify.Email,
      value,
      transformations
    )
  end

  def private_n_to_atom(_field_name, string) when is_binary(string),
    do: string |> String.upcase() |> String.to_atom()

  def private_n_to_atom(:status, key) when is_integer(key),
    do: InternalApi.Notifications.Notification.Rule.Notify.Status.value(key)

  def private_n_to_atom(:results, key) when is_integer(key),
    do: InternalApi.Notifications.Notification.Rule.Filter.Results.value(key)
end
