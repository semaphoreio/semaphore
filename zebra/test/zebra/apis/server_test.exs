defmodule Zebra.Apis.ServerTest do
  @moduledoc """
  What every API of zebra does with calls that the libraries answer, and with unusual messages.
  """
  use Zebra.DataCase

  alias InternalApi.Task.{ScheduleRequest, TaskService}
  alias Semaphore.Jobs.V1alpha

  setup do
    {:ok, channel} = GRPC.Stub.connect("localhost:50051")
    {:ok, channel: channel}
  end

  test "the text of an error arrives as it was written", %{channel: channel} do
    headers = %{"x-semaphore-org-id" => UUID.uuid4(), "x-semaphore-user-id" => UUID.uuid4()}

    for id <- ["100% ☃", "50%25", "a b+c\"\\", "line\nbreak"] do
      request = V1alpha.GetJobRequest.new(job_id: id)

      assert {:error, %GRPC.RPCError{status: 3, message: message}} =
               V1alpha.JobsApi.Stub.get_job(channel, request, metadata: headers)

      assert message == "Job id #{id} is invalid"
    end
  end

  test "a number that an enum doesn't have", %{channel: channel} do
    request =
      ScheduleRequest.new(
        jobs: [ScheduleRequest.Job.new()],
        request_token: UUID.uuid4(),
        fail_fast: 9
      )

    assert {:error, %GRPC.RPCError{status: 2}} = TaskService.Stub.schedule(channel, request)
  end

  test "a call without the headers of a user", %{channel: channel} do
    request = V1alpha.GetJobRequest.new(job_id: UUID.uuid4())

    assert {:error, %GRPC.RPCError{status: 2, message: "Internal Server Error"}} =
             V1alpha.JobsApi.Stub.get_job(channel, request)
  end

  test "a request of 10 MB is read", %{channel: channel} do
    request = Grpc.Health.V1.HealthCheckRequest.new(service: String.duplicate("x", 10_000_000))

    assert {:ok, %{status: 1}} =
             Grpc.Health.V1.Health.Stub.check(channel, request, timeout: 30_000)
  end
end
