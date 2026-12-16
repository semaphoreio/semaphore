defmodule Zebra.Models.JobTest do
  use Zebra.DataCase

  alias Zebra.Models.Job
  alias Zebra.Workers.Agent.HostedAgent, as: Agent
  alias Zebra.Workers.JobRequestFactory.JobRequest

  @org_id Ecto.UUID.generate()
  @project_id Ecto.UUID.generate()
  @agent_id Ecto.UUID.generate()

  describe ".create" do
    test "empty name => error" do
      assert {:error, "name: can't be blank"} =
               Zebra.Models.Job.create(
                 organization_id: @org_id,
                 project_id: @project_id,
                 index: 0,
                 priority: 75,
                 spec: %Semaphore.Jobs.V1alpha.Job.Spec{},
                 machine_type: "e1-standard-2",
                 machine_os_image: "ubuntu1804"
               )
    end

    test "empty organization_id => error" do
      assert {:error, "organization_id: can't be blank"} =
               Zebra.Models.Job.create(
                 project_id: @project_id,
                 index: 0,
                 priority: 75,
                 name: "Test",
                 spec: %Semaphore.Jobs.V1alpha.Job.Spec{},
                 machine_type: "e1-standard-2",
                 machine_os_image: "ubuntu1804"
               )
    end

    test "empty project_id => error" do
      assert {:error, "project_id: can't be blank"} =
               Zebra.Models.Job.create(
                 organization_id: @org_id,
                 index: 0,
                 priority: 75,
                 name: "Test",
                 spec: %Semaphore.Jobs.V1alpha.Job.Spec{},
                 machine_type: "e1-standard-2",
                 machine_os_image: "ubuntu1804"
               )
    end

    test "creates a new job" do
      spec = %Semaphore.Jobs.V1alpha.Job.Spec{
        agent: %Semaphore.Jobs.V1alpha.Job.Spec.Agent{
          machine: %Semaphore.Jobs.V1alpha.Job.Spec.Agent.Machine{
            type: "e1-standard-2",
            os_image: "ubuntu1804"
          }
        },
        project_id: @project_id
      }

      {:ok, job} =
        Zebra.Models.Job.create(
          organization_id: @org_id,
          project_id: @project_id,
          name: "test",
          index: 0,
          priority: 75,
          spec: spec,
          machine_type: "e1-standard-2",
          machine_os_image: "ubuntu1804"
        )

      assert job.organization_id == @org_id
      assert job.project_id == @project_id
      assert job.name == "test"
      assert job.index == 0
      assert job.priority == 75
      assert job.spec == Job.encode_spec(spec)
      assert job.machine_type == "e1-standard-2"
      assert job.machine_os_image == "ubuntu1804"
    end

    test "when machine_os_image is blank => it sets the default os_image for the machine_type" do
      {:ok, job1} =
        Zebra.Models.Job.create(
          organization_id: @org_id,
          project_id: @project_id,
          name: "test",
          spec: %Semaphore.Jobs.V1alpha.Job.Spec{},
          machine_type: "e1-standard-2"
        )

      {:ok, job2} =
        Zebra.Models.Job.create(
          organization_id: @org_id,
          project_id: @project_id,
          name: "test",
          spec: %Semaphore.Jobs.V1alpha.Job.Spec{},
          machine_type: "a1-standard-4"
        )

      assert job1.machine_os_image == "ubuntu1804"
      assert job2.machine_os_image == "macos-xcode13"
    end

    test "when machine_os_image is blank and the machine type is unknown => it leaves the os_image blank" do
      {:ok, job} =
        Zebra.Models.Job.create(
          organization_id: @org_id,
          project_id: @project_id,
          name: "test",
          spec: %Semaphore.Jobs.V1alpha.Job.Spec{},
          machine_type: "x1-standard-4"
        )

      assert job.machine_os_image == ""
    end

    test "when the machine_os_image is set => it leaves it intact" do
      {:ok, job} =
        Zebra.Models.Job.create(
          organization_id: @org_id,
          project_id: @project_id,
          name: "test",
          spec: %Semaphore.Jobs.V1alpha.Job.Spec{},
          machine_type: "x1-standard-4",
          machine_os_image: "xubuntu"
        )

      assert job.machine_os_image == "xubuntu"
    end

    test "it sets created_at and updated_at" do
      {:ok, job} =
        Zebra.Models.Job.create(
          organization_id: @org_id,
          project_id: @project_id,
          name: "test",
          spec: %Semaphore.Jobs.V1alpha.Job.Spec{},
          machine_type: "e1-standard-2"
        )

      assert job.created_at != nil
      assert job.updated_at != nil

      assert job.created_at == job.updated_at
    end
  end

  describe ".update" do
    test "it updates updated_at" do
      {:ok, job} = Support.Factories.Job.create(:pending)

      :timer.sleep(1000)

      old_updated_at = job.updated_at

      {:ok, job} = job |> Zebra.Models.Job.update()

      new_updated_at = job.updated_at

      assert DateTime.compare(old_updated_at, new_updated_at) == :lt
    end

    test "it updates the fields" do
      {:ok, job} = Support.Factories.Job.create(:pending)
      assert job.result != "passed"

      {:ok, job} = job |> Zebra.Models.Job.update(%{result: "passed"})

      assert job.result == "passed"
    end
  end

  describe ".force_finish" do
    test "forcefully finished the job with failed status and a reason" do
      {:ok, job} = Support.Factories.Job.create(:scheduled)

      assert {:ok, job} = Job.force_finish(job, "Santa said that he was naughty")

      assert Job.finished?(job)
      assert Job.failed?(job)
      assert job.failure_reason == "Santa said that he was naughty"
    end

    test "tries to finish the task" do
      {:ok, task} = Support.Factories.Task.create()
      {:ok, job} = Support.Factories.Job.create(:scheduled, %{build_id: task.id})

      assert {:ok, job} = Job.force_finish(job, "Santa said that he was naughty")

      task = Zebra.Models.Task |> where([t], t.id == ^task.id) |> Zebra.LegacyRepo.one()

      assert Job.finished?(job)
      assert Job.failed?(job)
      assert job.failure_reason == "Santa said that he was naughty"
      assert Zebra.Models.Task.finished?(task)
    end

    test "when sanitization raises => still finishes the job" do
      {:ok, job} = Support.Factories.Job.create(:scheduled, %{request: sensitive_request()})

      with_mock JobRequest, [:passthrough], sanitize: fn _ -> raise "boom" end do
        assert {:ok, finished} = Job.force_finish(job, "Santa said that he was naughty")

        assert Job.finished?(finished)
        assert finished.request == %{}
      end

      assert Job.reload(job).request == %{}
    end

    test "sanitizes the job request" do
      {:ok, job} = Support.Factories.Job.create(:scheduled, %{request: sensitive_request()})

      assert {:ok, job} = Job.force_finish(job, "Santa said that he was naughty")

      assert_fully_sanitized(job.request)
      assert_fully_sanitized(Job.reload(job).request)
    end
  end

  describe ".bulk_force_finish" do
    test "force fails a list of jobs" do
      {:ok, job1} = Support.Factories.Job.create(:enqueued)
      {:ok, job2} = Support.Factories.Job.create(:enqueued)

      Zebra.Models.Job.bulk_force_finish([job1.id, job2.id], "They were bad")

      job1 = Zebra.Models.Job.reload(job1)
      job2 = Zebra.Models.Job.reload(job2)

      assert job1.aasm_state == "finished"
      assert job1.result == "failed"
      refute is_nil(job1.finished_at)

      assert job2.aasm_state == "finished"
      assert job2.result == "failed"
      refute is_nil(job2.finished_at)
    end

    test "when sanitization raises => still finishes the job" do
      {:ok, job} = Support.Factories.Job.create(:enqueued, %{request: sensitive_request()})

      with_mock JobRequest, [:passthrough], sanitize: fn _ -> raise "boom" end do
        Zebra.Models.Job.bulk_force_finish([job.id], "They were bad")
      end

      reloaded = Job.reload(job)

      assert Job.finished?(reloaded)
      assert reloaded.request == %{}
    end

    test "sanitizes the job request" do
      {:ok, job} = Support.Factories.Job.create(:enqueued, %{request: sensitive_request()})

      Zebra.Models.Job.bulk_force_finish([job.id], "They were bad")

      assert_fully_sanitized(Job.reload(job).request)
    end
  end

  describe ".enqueue" do
    test "when the job is pending => saves request" do
      {:ok, job} = Support.Factories.Job.create(:pending)

      request = %{"fake" => "request"}
      rsa = Zebra.RSA.generate()

      assert {:ok, _} = Job.enqueue(job, request, rsa)
    end

    test "when the job is enqueued => error" do
      {:ok, job} = Support.Factories.Job.create(:enqueued)

      assert {:error, :invalid_transition} = Job.enqueue(job, %{}, nil)
    end

    test "when the job is scheduled => error" do
      {:ok, job} = Support.Factories.Job.create(:scheduled)

      assert {:error, :invalid_transition} = Job.enqueue(job, %{}, nil)
    end

    test "when the job is waiting => error" do
      {:ok, job} = Support.Factories.Job.create(:"waiting-for-agent")

      assert {:error, :invalid_transition} = Job.enqueue(job, %{}, nil)
    end

    test "when the job is started => error" do
      {:ok, job} = Support.Factories.Job.create(:started)

      assert {:error, :invalid_transition} = Job.enqueue(job, %{}, nil)
    end

    test "when the job is finished => error" do
      {:ok, job} = Support.Factories.Job.create(:finished)

      assert {:error, :invalid_transition} = Job.enqueue(job, %{}, nil)
    end
  end

  describe ".schedule" do
    test "when the job is pending => error" do
      {:ok, job} = Support.Factories.Job.create(:pending)

      assert {:error, :invalid_transition} = Job.schedule(job)
    end

    test "when the job is enqueued => error" do
      {:ok, job} = Support.Factories.Job.create(:enqueued)

      assert {:ok, job} = Job.schedule(job)
      assert Job.scheduled?(job)
      refute is_nil(job.scheduled_at)
    end

    test "when the job is scheduled => transitions" do
      {:ok, job} = Support.Factories.Job.create(:scheduled)

      assert {:error, :invalid_transition} = Job.schedule(job)
    end

    test "when the job is waiting => error" do
      {:ok, job} = Support.Factories.Job.create(:"waiting-for-agent")

      assert {:error, :invalid_transition} = Job.schedule(job)
    end

    test "when the job is started => error" do
      {:ok, job} = Support.Factories.Job.create(:started)

      assert {:error, :invalid_transition} = Job.schedule(job)
    end

    test "when the job is finished => error" do
      {:ok, job} = Support.Factories.Job.create(:finished, %{result: "passed"})

      assert {:error, :invalid_transition} = Job.schedule(job)
    end
  end

  describe ".bulk_schedule" do
    test "schedules jobs in a bulk" do
      {:ok, job1} = Support.Factories.Job.create(:enqueued)
      {:ok, job2} = Support.Factories.Job.create(:enqueued)

      Zebra.Models.Job.bulk_schedule([job1.id, job2.id])

      job1 = Zebra.Models.Job.reload(job1)
      job2 = Zebra.Models.Job.reload(job2)

      assert job1.aasm_state == "scheduled"
      refute is_nil(job1.scheduled_at)

      assert job2.aasm_state == "scheduled"
      refute is_nil(job2.scheduled_at)
    end
  end

  describe ".wait" do
    test "when the job is pending => error" do
      {:ok, job} = Support.Factories.Job.create(:pending)

      assert {:error, :invalid_transition} = Job.wait_for_agent(job)
    end

    test "when the job is enqueued => error" do
      {:ok, job} = Support.Factories.Job.create(:enqueued)

      assert {:error, :invalid_transition} = Job.wait_for_agent(job)
    end

    test "when the job is scheduled => transitions" do
      {:ok, job} = Support.Factories.Job.create(:scheduled)

      assert {:ok, job} = Job.wait_for_agent(job)
      assert Job.waiting_for_agent?(job)
    end

    test "when the job is waiting => error" do
      {:ok, job} = Support.Factories.Job.create(:"waiting-for-agent")

      assert {:error, :invalid_transition} = Job.wait_for_agent(job)
    end

    test "when the job is started => error" do
      {:ok, job} = Support.Factories.Job.create(:started)

      assert {:error, :invalid_transition} = Job.wait_for_agent(job)
    end

    test "when the job is finished => error" do
      {:ok, job} = Support.Factories.Job.create(:finished, %{result: "passed"})

      assert {:error, :invalid_transition} = Job.wait_for_agent(job)
    end
  end

  describe ".start" do
    test "when sanitization raises => still starts the job" do
      {:ok, job} = Support.Factories.Job.create(:scheduled, %{request: sensitive_request()})

      agent = %Agent{id: @agent_id, ip_address: "1.2.3.4", ctrl_port: 80}

      with_mock JobRequest, [:passthrough], sanitize: fn _ -> raise "boom" end do
        assert {:ok, started} = Job.start(job, agent, sanitize_request: true)

        assert started.aasm_state == "started"
        assert started.request == %{}
      end

      assert Job.reload(job).request == %{}
    end

    test "when the job is pending => error" do
      {:ok, job} = Support.Factories.Job.create(:pending)

      agent = %Agent{
        id: @agent_id,
        ip_address: "1.2.3.4",
        ctrl_port: 80
      }

      assert {:error, :invalid_transition} = Job.start(job, agent)
    end

    test "when the job is enqueued => error" do
      {:ok, job} = Support.Factories.Job.create(:enqueued)

      agent = %Agent{
        id: @agent_id,
        ip_address: "1.2.3.4",
        ctrl_port: 80
      }

      assert {:error, :invalid_transition} = Job.start(job, agent)
    end

    test "when the job is scheduled => transitions" do
      {:ok, job} = Support.Factories.Job.create(:scheduled)

      agent = %Agent{
        id: @agent_id,
        ip_address: "1.2.3.4",
        ctrl_port: 80
      }

      assert {:ok, job} = Job.start(job, agent)
      assert Job.started?(job)
      refute is_nil(job.started_at)
      assert job.agent_id == agent.id
      assert job.agent_ip_address == agent.ip_address
      assert job.agent_ctrl_port == agent.ctrl_port
    end

    test "when the job is waiting => transitions" do
      {:ok, job} = Support.Factories.Job.create(:"waiting-for-agent")

      agent = %Agent{
        id: @agent_id,
        name: "agent-007",
        ip_address: nil,
        ctrl_port: nil,
        auth_token: nil,
        ssh_port: nil
      }

      assert {:ok, job} = Job.start(job, agent)
      assert Job.started?(job)
      refute is_nil(job.started_at)
      assert job.agent_id == agent.id
      assert job.agent_name == agent.name
    end

    test "when the job is started => error" do
      {:ok, job} = Support.Factories.Job.create(:started)

      agent = %Agent{
        id: @agent_id,
        ip_address: "1.2.3.4",
        ctrl_port: 80
      }

      assert {:error, :invalid_transition} = Job.start(job, agent)
    end

    test "when the job is finished => error" do
      {:ok, job} = Support.Factories.Job.create(:finished, %{result: "passed"})

      agent = %Agent{
        id: @agent_id,
        ip_address: "1.2.3.4",
        ctrl_port: 80
      }

      assert {:error, :invalid_transition} = Job.start(job, agent)
    end
  end

  describe ".stop" do
    test "it stops the job" do
      [
        Support.Factories.Job.create(:pending),
        Support.Factories.Job.create(:enqueued),
        Support.Factories.Job.create(:scheduled),
        Support.Factories.Job.create(:started)
      ]
      |> Enum.map(fn job -> elem(job, 1) end)
      |> Enum.each(fn job ->
        assert {:ok, job} = Job.stop(job)

        assert Job.stopped?(job)
        assert Job.finished?(job)
      end)
    end

    test "when sanitization raises => still stops the job" do
      {:ok, job} = Support.Factories.Job.create(:started, %{request: sensitive_request()})

      with_mock JobRequest, [:passthrough], sanitize: fn _ -> raise "boom" end do
        assert {:ok, stopped} = Job.stop(job)

        assert Job.finished?(stopped)
        assert stopped.request == %{}
      end

      assert Job.reload(job).request == %{}
    end

    test "sanitizes the job request" do
      {:ok, job} = Support.Factories.Job.create(:started, %{request: sensitive_request()})

      assert {:ok, job} = Job.stop(job)

      assert_fully_sanitized(job.request)
      assert_fully_sanitized(Job.reload(job).request)
    end

    test "preserves whether execution ever started" do
      {:ok, enqueued_job} = Support.Factories.Job.create(:enqueued)
      {:ok, started_job} = Support.Factories.Job.create(:started)

      assert {:ok, enqueued_job} = Job.stop(enqueued_job)
      assert {:ok, started_job} = Job.stop(started_job)

      assert enqueued_job.started_at == nil
      refute is_nil(enqueued_job.finished_at)

      refute is_nil(started_job.started_at)
      refute is_nil(started_job.finished_at)
    end

    test "stops self-hosted job" do
      GrpcMock.stub(Support.FakeServers.SelfHosted, :stop_job, fn _, _ ->
        InternalApi.SelfHosted.StopJobResponse.new()
      end)

      [
        Support.Factories.Job.create(:pending, %{machine_type: "s1-job-test"}),
        Support.Factories.Job.create(:enqueued, %{machine_type: "s1-job-test"}),
        Support.Factories.Job.create(:scheduled, %{machine_type: "s1-job-test"}),
        Support.Factories.Job.create(:started, %{machine_type: "s1-job-test"})
      ]
      |> Enum.map(fn job -> elem(job, 1) end)
      |> Enum.each(fn job ->
        assert {:ok, job} = Job.stop(job)

        assert Job.stopped?(job)
        assert Job.finished?(job)
      end)
    end

    test "hosted job, agent reachable => sends terminate and leaves the release to teardown" do
      stub_release()
      {:ok, job} = Support.Factories.Job.create(:started, %{agent_id: @agent_id})

      with_mock HTTPoison, post: fn _, _, _, _ -> Support.HTTPMock.success() end do
        assert {:ok, job} = Job.stop(job)

        assert Job.stopped?(job)
        assert called(HTTPoison.post("https://1.2.3.4:443/jobs/terminate", :_, :_, :_))
      end

      refute_received {:released, _}
    end

    test "hosted job, agent unreachable => releases its agent" do
      stub_release()
      {:ok, job} = Support.Factories.Job.create(:started, %{agent_id: @agent_id})

      with_mock HTTPoison, post: fn _, _, _, _ -> Support.HTTPMock.failure() end do
        assert {:ok, job} = Job.stop(job)

        assert Job.stopped?(job)
        assert Job.finished?(job)
      end

      assert_received {:released, @agent_id}
    end

    test "hosted job, agent answers with an error => releases its agent" do
      stub_release()
      {:ok, job} = Support.Factories.Job.create(:started, %{agent_id: @agent_id})
      response = {:ok, %HTTPoison.Response{body: "signature is invalid", status_code: 401}}

      with_mock HTTPoison, post: fn _, _, _, _ -> response end do
        assert {:ok, job} = Job.stop(job)

        assert Job.stopped?(job)
      end

      assert_received {:released, @agent_id}
    end

    test "hosted job, agent unreachable and release fails => still stops the job" do
      GrpcMock.stub(Support.FakeServers.ChmuraApi, :release_agent, fn _, _ ->
        raise "chmura is down"
      end)

      {:ok, job} = Support.Factories.Job.create(:started, %{agent_id: @agent_id})

      with_mock HTTPoison, post: fn _, _, _, _ -> Support.HTTPMock.failure() end do
        assert {:ok, job} = Job.stop(job)

        assert Job.stopped?(job)
        assert Job.finished?(Job.reload(job))
      end
    end

    test "hosted job, agent unreachable and chmura slow => the release times out quickly" do
      GrpcMock.stub(Support.FakeServers.ChmuraApi, :release_agent, fn _, _ ->
        :timer.sleep(8_000)
        %InternalApi.Chmura.ReleaseAgentResponse{}
      end)

      {:ok, job} = Support.Factories.Job.create(:started, %{agent_id: @agent_id})

      with_mock HTTPoison, post: fn _, _, _, _ -> Support.HTTPMock.failure() end do
        {micros, result} = :timer.tc(fn -> Job.stop(job) end)

        assert {:ok, job} = result
        assert Job.stopped?(job)
        assert micros < 6_000_000
      end
    end

    test "hosted job with an agent but no agent address => releases its agent" do
      stub_release()

      {:ok, job} =
        Support.Factories.Job.create(:scheduled, %{agent_id: @agent_id, agent_ip_address: nil})

      with_mock HTTPoison, post: fn _, _, _, _ -> Support.HTTPMock.success() end do
        assert {:ok, job} = Job.stop(job)

        assert Job.stopped?(job)
        refute called(HTTPoison.post(:_, :_, :_, :_))
      end

      assert_received {:released, @agent_id}
    end

    test "hosted job without an agent => nothing to release" do
      stub_release()

      [
        Support.Factories.Job.create(:pending),
        Support.Factories.Job.create(:enqueued),
        Support.Factories.Job.create(:scheduled)
      ]
      |> Enum.map(fn job -> elem(job, 1) end)
      |> Enum.each(fn job ->
        assert job.agent_id in [nil, ""]

        with_mock HTTPoison, post: fn _, _, _, _ -> Support.HTTPMock.failure() end do
          assert {:ok, job} = Job.stop(job)

          assert Job.stopped?(job)
        end
      end)

      refute_received {:released, _}
    end

    test "self-hosted job => never releases a hosted agent" do
      stub_release()

      GrpcMock.stub(Support.FakeServers.SelfHosted, :stop_job, fn _, _ ->
        raise "self-hosted hub is down"
      end)

      {:ok, job} =
        Support.Factories.Job.create(:started, %{machine_type: "s1-job-test", agent_id: @agent_id})

      assert {:ok, job} = Job.stop(job)
      assert Job.stopped?(job)

      refute_received {:released, _}
    end

    test "stops self-hosted job even if self hosted grpc endpoint fails" do
      GrpcMock.stub(Support.FakeServers.SelfHosted, :stop_job, fn _, _ ->
        raise "muahhahaaha"
      end)

      {:ok, job} = Support.Factories.Job.create(:started, %{machine_type: "s1-job-test"})

      assert {:ok, job} = Job.stop(job)

      assert Job.stopped?(job)
      assert Job.finished?(job)
    end

    test "tries to finish the task" do
      {:ok, task} = Support.Factories.Task.create()
      {:ok, job} = Support.Factories.Job.create(:scheduled, %{build_id: task.id})

      assert {:ok, job} = Job.stop(job)

      task = Zebra.Models.Task |> where([t], t.id == ^task.id) |> Zebra.LegacyRepo.one()

      assert Job.finished?(job)
      assert Job.stopped?(job)
      assert Zebra.Models.Task.finished?(task)
    end
  end

  describe ".finish" do
    test "when job is in any other state => transitions" do
      [
        Support.Factories.Job.create(:pending),
        Support.Factories.Job.create(:enqueued),
        Support.Factories.Job.create(:scheduled),
        Support.Factories.Job.create(:"waiting-for-agent")
      ]
      |> Enum.map(fn job -> elem(job, 1) end)
      |> Enum.each(fn job ->
        assert {:ok, job} = Job.finish(job, "passed")
        assert Job.finished?(job)
        assert Job.passed?(job)
        refute is_nil(job.finished_at)
      end)
    end

    test "when job is already finished => error" do
      {:ok, job} = Support.Factories.Job.create(:finished, %{result: "passed"})

      assert {:error, :invalid_transition} = Job.finish(job, "passed")
    end

    test "when the result is passed => finishes the job" do
      {:ok, job} = Support.Factories.Job.create(:started)

      assert {:ok, job} = Job.finish(job, "passed")

      assert Job.finished?(job)
      assert Job.passed?(job)
      refute is_nil(job.finished_at)
    end

    test "when sanitization raises => still finishes the job" do
      {:ok, job} = Support.Factories.Job.create(:started, %{request: sensitive_request()})

      with_mock JobRequest, [:passthrough], sanitize: fn _ -> raise "boom" end do
        assert {:ok, finished} = Job.finish(job, "passed")

        assert Job.finished?(finished)
        assert finished.request == %{}
      end

      assert Job.reload(job).request == %{}
    end

    test "when the request is malformed => still finishes the job" do
      malformed = %{
        "env_vars" => [%{"name" => "MY_SECRET", "leftover" => "s3cr3t"}],
        "compose" => %{"containers" => [%{"name" => "main"}], "image_pull_credentials" => []}
      }

      {:ok, job} = Support.Factories.Job.create(:started, %{request: malformed})

      assert {:ok, job} = Job.finish(job, "passed")

      assert Job.finished?(job)
      refute secrets_present?(Job.reload(job).request)
    end

    test "sanitizes the job request" do
      {:ok, job} = Support.Factories.Job.create(:started, %{request: sensitive_request()})

      assert {:ok, job} = Job.finish(job, "passed")

      assert_fully_sanitized(job.request)
      assert_fully_sanitized(Job.reload(job).request)
    end

    test "when the result is failed => finishes the job" do
      {:ok, job} = Support.Factories.Job.create(:started)

      assert {:ok, job} = Job.finish(job, "failed")

      assert Job.finished?(job)
      assert Job.failed?(job)
      refute is_nil(job.finished_at)
    end

    test "when the result is nil => error" do
      {:ok, job} = Support.Factories.Job.create(:started)

      assert {:error, :result_cant_be_nil} = Job.finish(job, nil)
    end

    test "tries to finish the task" do
      {:ok, task} = Support.Factories.Task.create()
      {:ok, job} = Support.Factories.Job.create(:started, %{build_id: task.id})

      assert {:ok, job} = Job.finish(job, "passed")

      task = Zebra.Models.Task |> where([t], t.id == ^task.id) |> Zebra.LegacyRepo.one()

      assert Job.finished?(job)
      assert Job.passed?(job)
      assert Zebra.Models.Task.finished?(task)
    end
  end

  describe "credentials on terminal transitions" do
    @ssh_key "fake-debug-ssh-key"

    test ".finish drops the debug SSH key and keeps the agent token" do
      {:ok, job} = Support.Factories.Job.create(:started, %{private_ssh_key: @ssh_key})

      assert {:ok, finished} = Job.finish(job, "passed")

      assert is_nil(finished.private_ssh_key)
      reloaded = Job.reload(job)
      assert is_nil(reloaded.private_ssh_key)
      # post-job processing still needs the token after the job finishes
      assert reloaded.agent_auth_token == "lol"
    end

    test ".stop terminates the agent with its token, then drops the debug SSH key" do
      {:ok, job} = Support.Factories.Job.create(:started, %{private_ssh_key: @ssh_key})

      with_mock Zebra.Workers.Agent.HostedAgent, [:passthrough],
        send: fn _host, _port, _token, _path, _body -> :ok end do
        assert {:ok, stopped} = Job.stop(job)
        assert Job.stopped?(stopped)

        assert_called(
          Zebra.Workers.Agent.HostedAgent.send("1.2.3.4", 443, "lol", "/jobs/terminate", :_)
        )
      end

      reloaded = Job.reload(job)
      assert is_nil(reloaded.private_ssh_key)
      assert reloaded.agent_auth_token == "lol"
    end

    test ".force_finish drops the debug SSH key" do
      {:ok, job} = Support.Factories.Job.create(:scheduled, %{private_ssh_key: @ssh_key})

      assert {:ok, _} = Job.force_finish(job, "Santa said that he was naughty")

      assert is_nil(Job.reload(job).private_ssh_key)
    end

    test ".bulk_force_finish drops the debug SSH key even though it does not load the column" do
      {:ok, job1} = Support.Factories.Job.create(:enqueued, %{private_ssh_key: @ssh_key})
      {:ok, job2} = Support.Factories.Job.create(:enqueued, %{private_ssh_key: @ssh_key})

      Job.bulk_force_finish([job1.id, job2.id], "They were bad")

      assert Job.finished?(Job.reload(job1))
      assert is_nil(Job.reload(job1).private_ssh_key)
      assert is_nil(Job.reload(job2).private_ssh_key)
    end

    test "the debug SSH key is kept while the job is running" do
      {:ok, job} = Support.Factories.Job.create(:scheduled, %{private_ssh_key: @ssh_key})

      agent = %Zebra.Workers.Agent.HostedAgent{
        id: Ecto.UUID.generate(),
        name: "",
        ip_address: "1.2.3.4",
        ctrl_port: 443,
        auth_token: "lol",
        ssh_port: 22
      }

      assert {:ok, started} = Job.start(job, agent, sanitize_request: true)

      assert Job.started?(started)
      assert Job.reload(job).private_ssh_key == @ssh_key
    end

    test ".finish of a job that never got a key still finishes" do
      {:ok, job} = Support.Factories.Job.create(:pending)

      assert {:ok, finished} = Job.finish(job, "failed")
      assert Job.finished?(finished)
      assert is_nil(Job.reload(job).private_ssh_key)
    end
  end

  describe ".detect_type" do
    test "when it is a pipeline job => pipeline_job" do
      {:ok, task} = Support.Factories.Task.create()
      {:ok, job} = Support.Factories.Job.create(:started, %{build_id: task.id})

      assert Job.detect_type(job) == :pipeline_job
    end

    test "when it is a debug job => debug_job" do
      {:ok, job} = Support.Factories.Job.create(:started, %{build_id: nil})
      {:ok, _} = Support.Factories.Debug.create_for_job(nil, job.id)

      assert Job.detect_type(job) == :debug_job
    end

    test "when it is a project level debug job => project_debug_job" do
      {:ok, job} = Support.Factories.Job.create(:started, %{build_id: nil})

      assert Job.detect_type(job) == :project_debug_job
    end
  end

  describe ".claim_and_delete_expired_jobs" do
    test "claims and deletes expired jobs in a transaction" do
      now = DateTime.utc_now() |> DateTime.truncate(:second)
      past = DateTime.add(now, -3600, :second)

      project_id = Ecto.UUID.generate()
      artifact_store_id = Ecto.UUID.generate()

      Ecto.Adapters.SQL.query!(
        Zebra.LegacyRepo,
        "INSERT INTO projects (id, artifact_store_id) VALUES ($1, $2)",
        [Ecto.UUID.dump!(project_id), Ecto.UUID.dump!(artifact_store_id)]
      )

      {:ok, job} =
        Support.Factories.Job.create(:finished, %{
          project_id: project_id,
          expires_at: past
        })

      {:ok, _deleted_stop_requests, deleted_jobs} = Job.claim_and_delete_expired_jobs(10)

      assert deleted_jobs >= 1

      # Verify the job is actually deleted
      assert Zebra.LegacyRepo.get(Zebra.Models.Job, job.id) == nil
    end

    test "returns 0 counts when no expired jobs exist" do
      {:ok, deleted_stop_requests, deleted_jobs} = Job.claim_and_delete_expired_jobs(10)

      assert deleted_stop_requests == 0
      assert deleted_jobs == 0
    end

    test "does not claim jobs with future expires_at" do
      now = DateTime.utc_now() |> DateTime.truncate(:second)
      future = DateTime.add(now, 3600, :second)

      {:ok, job} =
        Support.Factories.Job.create(:finished, %{
          expires_at: future
        })

      {:ok, _deleted_stop_requests, deleted_jobs} = Job.claim_and_delete_expired_jobs(10)

      assert deleted_jobs == 0

      # Verify the job still exists
      assert Zebra.LegacyRepo.get(Zebra.Models.Job, job.id) != nil
    end

    test "deletes the build when its last job is deleted" do
      past = DateTime.utc_now() |> DateTime.add(-3600, :second) |> DateTime.truncate(:second)

      {:ok, task} = Support.Factories.Task.create()
      {:ok, _} = Support.Factories.Job.create(:finished, %{build_id: task.id, expires_at: past})
      {:ok, _} = Support.Factories.Job.create(:finished, %{build_id: task.id, expires_at: past})

      {:ok, _deleted_stop_requests, deleted_jobs} = Job.claim_and_delete_expired_jobs(10)

      assert deleted_jobs == 2
      assert Zebra.LegacyRepo.get(Zebra.Models.Task, task.id) == nil
    end

    test "keeps the build while it still has a job" do
      now = DateTime.utc_now() |> DateTime.truncate(:second)

      {:ok, task} = Support.Factories.Task.create()

      {:ok, _} =
        Support.Factories.Job.create(:finished, %{
          build_id: task.id,
          expires_at: DateTime.add(now, -3600, :second)
        })

      {:ok, kept} =
        Support.Factories.Job.create(:finished, %{
          build_id: task.id,
          expires_at: DateTime.add(now, 3600, :second)
        })

      {:ok, _deleted_stop_requests, deleted_jobs} = Job.claim_and_delete_expired_jobs(10)

      assert deleted_jobs == 1
      assert Zebra.LegacyRepo.get(Zebra.Models.Job, kept.id) != nil
      assert Zebra.LegacyRepo.get(Zebra.Models.Task, task.id) != nil
    end

    test "keeps builds of jobs that were not deleted" do
      past = DateTime.utc_now() |> DateTime.add(-3600, :second) |> DateTime.truncate(:second)

      {:ok, other_task} = Support.Factories.Task.create()
      {:ok, _} = Support.Factories.Job.create(:finished, %{build_id: nil, expires_at: past})

      {:ok, _deleted_stop_requests, deleted_jobs} = Job.claim_and_delete_expired_jobs(10)

      assert deleted_jobs == 1
      assert Zebra.LegacyRepo.get(Zebra.Models.Task, other_task.id) != nil
    end
  end

  describe ".create_copy" do
    setup do
      {:ok, original} =
        Support.Factories.Job.create(:finished, %{
          result: "passed",
          index: 3,
          priority: 60,
          deployment_target_id: Ecto.UUID.generate(),
          repository_id: Ecto.UUID.generate(),
          request: %{
            "job_id" => Ecto.UUID.generate(),
            "job_name" => "RSpec 1/3",
            "env_vars" => [
              %{"name" => "SEMAPHORE_GIT_BRANCH", "value" => "bWFzdGVy"},
              %{"name" => "SEMAPHORE_GIT_SHA", "value" => "SEVBRA=="}
            ]
          }
        })

      {:ok, original: original, task_id: Ecto.UUID.generate()}
    end

    test "returns a fresh copy row carrying original_job_id lineage", ctx do
      {:ok, copy} = Job.create_copy(ctx.original, ctx.task_id)

      assert copy.id != ctx.original.id
      assert copy.original_job_id == ctx.original.id
      assert copy.build_id == ctx.task_id
    end

    test "is born finished + passed", ctx do
      {:ok, copy} = Job.create_copy(ctx.original, ctx.task_id)

      assert copy.aasm_state == Job.state_finished()
      assert copy.result == Job.result_passed()
    end

    test "preserves the original's timestamps, never stamps now (D-03)", ctx do
      {:ok, copy} = Job.create_copy(ctx.original, ctx.task_id)

      assert copy.created_at == ctx.original.created_at
      assert copy.started_at == ctx.original.started_at
      assert copy.finished_at == ctx.original.finished_at
    end

    test "clones expires_at from the original (D-08 — copy ages with the original)", ctx do
      expiry = DateTime.utc_now() |> DateTime.add(3600, :second) |> DateTime.truncate(:second)

      {:ok, original} =
        Support.Factories.Job.create(:finished, %{result: "passed", expires_at: expiry})

      {:ok, copy} = Job.create_copy(original, ctx.task_id)

      assert copy.expires_at == original.expires_at
      assert copy.expires_at == expiry
    end

    test "a nil expires_at on the original stays nil on the copy", ctx do
      assert is_nil(ctx.original.expires_at)

      {:ok, copy} = Job.create_copy(ctx.original, ctx.task_id)

      assert is_nil(copy.expires_at)
    end

    test "ACCEPTED EDGE (user decision 2026-07-06): a copy with a past cloned expires_at is claimable by the retention sweeper — intended near-expiry behavior, not a bug",
         ctx do
      now = DateTime.utc_now() |> DateTime.truncate(:second)
      past = DateTime.add(now, -3600, :second)
      project_id = Ecto.UUID.generate()
      artifact_store_id = Ecto.UUID.generate()

      Ecto.Adapters.SQL.query!(
        Zebra.LegacyRepo,
        "INSERT INTO projects (id, artifact_store_id) VALUES ($1, $2)",
        [Ecto.UUID.dump!(project_id), Ecto.UUID.dump!(artifact_store_id)]
      )

      {:ok, original} =
        Support.Factories.Job.create(:finished, %{
          result: "passed",
          project_id: project_id,
          expires_at: past
        })

      {:ok, copy} = Job.create_copy(original, ctx.task_id)
      assert copy.expires_at == past

      {:ok, _deleted_stop_requests, deleted_jobs} = Job.claim_and_delete_expired_jobs(10)

      assert deleted_jobs >= 1
      # The copy row is swept exactly like any other expired job. Accepted residual
      # risk at ~400-day retention (T-02-03): rerunning a pipeline whose originals are
      # about to expire is a negligible window — documented, not mitigated here.
      assert Zebra.LegacyRepo.get(Zebra.Models.Job, copy.id) == nil
    end

    test "clones identity, spec and display columns from the original", ctx do
      {:ok, copy} = Job.create_copy(ctx.original, ctx.task_id)

      assert copy.name == ctx.original.name
      assert copy.index == ctx.original.index
      assert copy.machine_type == ctx.original.machine_type
      assert copy.machine_os_image == ctx.original.machine_os_image
      assert copy.spec == ctx.original.spec
      assert copy.organization_id == ctx.original.organization_id
      assert copy.project_id == ctx.original.project_id
      assert copy.deployment_target_id == ctx.original.deployment_target_id
      assert copy.repository_id == ctx.original.repository_id
      assert copy.priority == ctx.original.priority
    end

    test "clones request so job read surfaces do not crash on a copy row (finding 10)", ctx do
      {:ok, copy} = Job.create_copy(ctx.original, ctx.task_id)

      assert copy.request == ctx.original.request
      refute is_nil(copy.request)

      # internal_job_api.get_agent_payload reads job.request via Poison.encode!/1
      assert is_binary(Poison.encode!(copy.request))

      # public_job_api serializer reads job.request + job.spec — must not crash on a copy
      serialized = Zebra.Apis.PublicJobApi.Serializer.serialize(copy)
      assert %Semaphore.Jobs.V1alpha.Job{} = serialized
    end

    test "forces runtime-only execution fields to their zero value (a copy never executed)",
         ctx do
      # sanity: the original DID carry runtime execution fields
      refute is_nil(ctx.original.agent_ip_address)

      {:ok, copy} = Job.create_copy(ctx.original, ctx.task_id)

      assert is_nil(copy.port)
      assert is_nil(copy.agent_id)
      assert is_nil(copy.agent_name)
      assert is_nil(copy.agent_ip_address)
      assert is_nil(copy.agent_ctrl_port)
      assert is_nil(copy.agent_auth_token)
      assert is_nil(copy.private_ssh_key)
      assert is_nil(copy.failure_reason)
    end

    test "a plain job created via Job.create/1 has original_job_id == nil (backward compatible)" do
      {:ok, job} =
        Job.create(
          organization_id: Ecto.UUID.generate(),
          project_id: Ecto.UUID.generate(),
          name: "plain",
          index: 0,
          priority: 50,
          spec: %Semaphore.Jobs.V1alpha.Job.Spec{},
          machine_type: "e1-standard-2",
          machine_os_image: "ubuntu1804"
        )

      assert is_nil(job.original_job_id)
    end

    test "D-05 one-hop flattening: a copy of a copy points at the terminal executed job, never an intermediate copy",
         ctx do
      {:ok, first_copy} = Job.create_copy(ctx.original, ctx.task_id)
      assert first_copy.original_job_id == ctx.original.id

      second_task_id = Ecto.UUID.generate()
      {:ok, second_copy} = Job.create_copy(first_copy, second_task_id)

      # flattens to the terminal executed job (original), NOT the intermediate copy
      assert second_copy.original_job_id == ctx.original.id
      refute second_copy.original_job_id == first_copy.id
    end

    test "security (V5): org/project ids come from the original row, never caller-supplied params",
         ctx do
      # create_copy/2 takes only (original, task_id) — there is no caller-supplied
      # org/project param, so a copy cannot be minted into a different tenant.
      {:ok, copy} = Job.create_copy(ctx.original, ctx.task_id)

      assert copy.organization_id == ctx.original.organization_id
      assert copy.project_id == ctx.original.project_id
    end
  end

  @secret_value "s3cr3t"
  @secret_file_content "//registry/:_authToken=abc"

  # Asserts on the actual values, not just JobRequest.sanitized?/1, which
  # inspects env vars only and so cannot see an unsanitized file.
  defp assert_fully_sanitized(request) do
    assert JobRequest.sanitized?(request)

    Enum.each(request["env_vars"], fn env_var ->
      if env_var["name"] == "MY_SECRET" do
        assert env_var["value"] == "{SANITIZED}"
      end
    end)

    Enum.each(request["files"], fn file ->
      assert file["content"] == "{SANITIZED}",
             "file #{file["path"]} was not sanitized: #{inspect(file["content"])}"
    end)

    refute secrets_present?(request)
  end

  # Shape independent backstop: no secret material anywhere in the request.
  defp secrets_present?(request) do
    encoded = Poison.encode!(request)

    String.contains?(encoded, Base.encode64(@secret_value)) or
      String.contains?(encoded, Base.encode64(@secret_file_content)) or
      String.contains?(encoded, @secret_value) or
      String.contains?(encoded, @secret_file_content)
  end

  # Records every release chmura receives as {:released, agent_id} in the test process.
  defp stub_release do
    test_pid = self()

    GrpcMock.stub(Support.FakeServers.ChmuraApi, :release_agent, fn req, _ ->
      send(test_pid, {:released, req.agent_id})
      %InternalApi.Chmura.ReleaseAgentResponse{}
    end)
  end

  defp sensitive_request do
    %{
      "env_vars" => [
        JobRequest.env_var("SEMAPHORE_JOB_ID", "job-id"),
        JobRequest.env_var("MY_SECRET", @secret_value)
      ],
      "files" => [
        JobRequest.file("/home/semaphore/.npmrc", @secret_file_content, "0600")
      ]
    }
  end
end
