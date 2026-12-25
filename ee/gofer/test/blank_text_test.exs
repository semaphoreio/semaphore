defmodule Gofer.BlankTextTest do
  @moduledoc """
  Only empty text is stored as nothing. Blank text, and spaces around a text, stay as they are.
  """
  use ExUnit.Case, async: true

  alias Gofer.Deployment.Model.Deployment
  alias Gofer.Deployment.Model.Deployment.{EncryptedSecret, ObjectRule, SubjectRule}
  alias Gofer.DeploymentTrigger.Model.DeploymentTrigger
  alias Gofer.Switch.Model.Switch
  alias Gofer.SwitchTrigger.Model.SwitchTrigger
  alias Gofer.Target.Model.Target
  alias Gofer.TargetTrigger.Model.TargetTrigger

  # The fields with text of each model, those that are required first
  @schemas %{
    Deployment =>
      {~w(name organization_id project_id created_by updated_by unique_token)a,
       ~w(description url bookmark_parameter1 bookmark_parameter2 bookmark_parameter3)a},
    EncryptedSecret =>
      {~w(requester_id unique_token)a, ~w(error_message key_id aes256_key init_vector payload)a},
    ObjectRule => {[], ~w(pattern)a},
    SubjectRule => {[], ~w(subject_id)a},
    DeploymentTrigger =>
      {~w(triggered_by git_ref_type git_ref_label switch_trigger_id target_name request_token)a,
       ~w(pipeline_id parameter1 parameter2 parameter3 result reason)a},
    Switch =>
      {~w(ppl_id branch_name)a,
       ~w(label git_ref_type project_id commit_sha working_dir commit_range yml_file_name pr_base
          pr_sha)a},
    SwitchTrigger => {~w(triggered_by request_token)a, []},
    Target => {~w(name pipeline_path)a, ~w(auto_promote_when deployment_target)a},
    TargetTrigger =>
      {~w(target_name schedule_request_token)a,
       ~w(scheduled_ppl_id error_response processing_result)a}
  }

  for {schema, {required, optional}} <- @schemas do
    test "text of #{inspect(schema)}" do
      for field <- unquote(optional),
          {given, stored} <- [{"  ", "  "}, {" a\n", " a\n"}, {"", empty(unquote(schema), field)}] do
        assert {field, given, stored, nil} == cast(unquote(schema), field, given)
      end
    end

    test "required text of #{inspect(schema)}" do
      for field <- unquote(required),
          {given, stored, error} <- [
            {"  ", nil, "can't be blank"},
            {" a\n", " a\n", nil},
            {"", nil, "can't be blank"}
          ],
          {field, given} != {:name, " a\n"} do
        assert {field, given, stored, error} == cast(unquote(schema), field, given)
      end
    end
  end

  defp cast(schema, field, given) do
    changeset = schema.changeset(struct(schema), %{to_string(field) => given})

    error = with {message, _} <- changeset.errors[field], do: message
    {field, given, Ecto.Changeset.get_field(changeset, field), error}
  end

  defp empty(schema, field), do: schema |> struct() |> Map.get(field)

  test "text in lists" do
    for {schema, field} <- [{Switch, :prev_ppl_artefact_ids}, {SwitchTrigger, :target_names}] do
      changeset = schema.changeset(struct(schema), %{to_string(field) => ["", " ", "a"]})

      assert [" ", "a"] == Ecto.Changeset.get_field(changeset, field)
    end
  end

  test "the result of a pipeline" do
    params = %{"ppl_done" => true, "ppl_result" => "passed", "ppl_result_reason" => " "}

    assert %{ppl_result_reason: " "} = Switch.changeset_update(%Switch{}, params).changes
  end

  test "blank text doesn't replace a required one, nor pass when it is stored already" do
    error = [pipeline_path: {"can't be blank", [validation: :required]}]

    for {stored, given} <- [{"a.yml", " "}, {" ", " "}, {" ", ""}, {" ", nil}, {"a.yml", nil}] do
      target = %Target{name: "a", switch_id: "1", pipeline_path: stored}
      changeset = Target.changeset(target, %{"pipeline_path" => given})

      assert {stored, given, error, %{}} == {stored, given, changeset.errors, changeset.changes}
    end

    stored = %Target{name: "a", switch_id: "1", pipeline_path: " "}
    assert error == Target.changeset(stored, %{}).errors
  end

  test "patterns of rules" do
    for mode <- [:EXACT, :REGEX],
        {pattern, valid?} <- [{" ", false}, {"", false}, {" a", true}] do
      params = %{type: :BRANCH, match_mode: mode, pattern: pattern}
      assert {pattern, valid?} == {pattern, ObjectRule.changeset(%ObjectRule{}, params).valid?}
    end
  end

  test "the name of a secret" do
    changeset = Deployment.put_secret(%Deployment{}, %{secret_id: " 1 ", secret_name: " "})

    assert %{secret_id: " 1 "} == changeset.changes
    assert [secret_name: {"can't be blank", [validation: :required]}] == changeset.errors
  end
end
