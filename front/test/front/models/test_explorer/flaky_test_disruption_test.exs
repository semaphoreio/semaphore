defmodule Front.Models.TestExplorer.FlakyTestDisruptionTest do
  use ExUnit.Case

  alias Front.Models.TestExplorer.FlakyTestDisruption, as: FT

  describe "from_proto/1" do
    test "keeps a failure whose job is not found" do
      Support.Stubs.init()
      on_exit(&Support.Stubs.init/0)

      GrpcMock.stub(InternalJobMock, :describe, fn _, _ ->
        InternalApi.ServerFarm.Job.DescribeResponse.new(
          status:
            InternalApi.ResponseStatus.new(
              code: InternalApi.ResponseStatus.Code.value(:BAD_PARAM)
            )
        )
      end)

      run_id = UUID.uuid4()

      disruption =
        FT.from_proto(%{
          context: "main",
          hash: "a41c9e07",
          run_id: run_id,
          timestamp: %{seconds: 1_764_600_000}
        })

      assert %FT{context: "main", hash: "a41c9e07", run_id: ^run_id, url: ""} = disruption
    end
  end

  describe "git_user_or_empty/1" do
    test "returns git_user if it is present and not nil" do
      ppl = %{triggerer: %{git_user: "test_user"}}
      assert FT.git_user_or_empty(ppl) == "test_user"
    end

    test "returns empty string if git_user is nil" do
      ppl = %{triggerer: %{git_user: nil}}
      assert FT.git_user_or_empty(ppl) == ""
    end

    test "returns empty string if ppl does not have necessary structure" do
      ppl = %{a_different_structure: %{other_field: "other_data"}}
      assert FT.git_user_or_empty(ppl) == ""
    end
  end
end
