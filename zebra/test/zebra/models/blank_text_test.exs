defmodule Zebra.Models.BlankTextTest do
  @moduledoc """
  Only empty text is stored as nothing. Blank text, and spaces around a text, stay as they are.
  """
  use ExUnit.Case, async: true

  alias Zebra.Models.{Debug, Job, JobStopRequest, Task}

  # What each field has when the text is empty
  @optional [
    {Job, :failure_reason, nil},
    {Job, :machine_os_image, ""},
    {Job, :agent_name, ""},
    {Job, :agent_ip_address, nil},
    {Job, :agent_auth_token, nil},
    {Job, :private_ssh_key, nil},
    {Task, :version, nil}
  ]

  @required [{Job, :name}, {Job, :machine_type}]

  @one_of [
    {Job, :result},
    {Task, :result},
    {Task, :fail_fast_strategy},
    {Debug, :debugged_type},
    {JobStopRequest, :state},
    {JobStopRequest, :result},
    {JobStopRequest, :result_reason}
  ]

  test "text that isn't required" do
    for {model, field, empty} <- @optional,
        {given, stored} <- [{"  ", "  "}, {" a\n", " a\n"}, {"", empty}] do
      assert {field, given, stored, nil} == cast(model, field, given)
    end
  end

  test "required text" do
    for {model, field} <- @required,
        {given, stored, error} <- [
          {" a\n", " a\n", nil},
          {"  ", nil, "can't be blank"},
          {"", nil, "can't be blank"}
        ] do
      assert {field, given, stored, error} == cast(model, field, given)
    end
  end

  test "blank text isn't one of the values of a list" do
    for {model, field} <- @one_of do
      assert {^field, "  ", _stored, error} = cast(model, field, "  ")
      assert error in ["is invalid", "can't be blank"]
      assert {^field, "", nil, _error} = cast(model, field, "")
    end
  end

  defp cast(model, field, given) do
    changeset = model.changeset(struct(model), %{field => given})

    error =
      case changeset.errors[field] do
        {message, _details} -> message
        nil -> nil
      end

    {field, given, Ecto.Changeset.get_field(changeset, field), error}
  end
end
