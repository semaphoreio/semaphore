defmodule Projecthub.LogLinesTest do
  use ExUnit.Case

  import ExUnit.CaptureLog

  test "a request that calls other services logs the request and the answer, nothing else" do
    FunRegistry.set!(Support.FakeServices.ProjectService, :list, fn _req, _stream ->
      alias InternalApi.Projecthub, as: PH

      %PH.ListResponse{
        metadata: %PH.ResponseMeta{
          status: %PH.ResponseMeta.Status{code: PH.ResponseMeta.Code.value(:OK)}
        },
        pagination: %PH.PaginationResponse{total_entries: 0, total_pages: 1}
      }
    end)

    FunRegistry.set!(Support.FakeServices.RbacService, :list_accessible_projects, fn _, _ ->
      %InternalApi.RBAC.ListAccessibleProjectsResponse{project_ids: []}
    end)

    log =
      capture_log(fn ->
        assert %{status_code: 200} =
                 HTTPoison.get!("http://localhost:4000/api/v1alpha/projects", [
                   {"x-semaphore-org-id", "11111111-1111-4111-8111-111111111111"},
                   {"x-semaphore-user-id", "33333333-3333-4333-8333-333333333333"},
                   {"x-request-id", "1"}
                 ])

        # The connections to the other services are closed after the answer.
        Process.sleep(300)
      end)

    assert [request, answer] = Regex.scan(~r/\[(?:debug|info|warning|error)\] .*/, log)
    assert hd(request) =~ "GET /api/v1alpha/projects"
    assert hd(answer) =~ ~r/Sent 200 in /
  end
end
