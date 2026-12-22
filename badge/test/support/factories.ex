defmodule Support.Factories do
  def response_meta(code \\ :OK) do
    %InternalApi.Projecthub.ResponseMeta{
      status: %InternalApi.Projecthub.ResponseMeta.Status{
        code: InternalApi.Projecthub.ResponseMeta.Code.value(code)
      }
    }
  end

  def status(code \\ :OK) do
    %InternalApi.Status{
      code: Google.Rpc.Code.value(code),
      message: ""
    }
  end

  def project(meta \\ [], spec \\ []) do
    meta_def = [
      id: "12345678-1234-5678-0000-010101010101",
      name: "testproject",
      owner_id: "12345678-1234-5678-0000-010101010101",
      description: "This is a project"
    ]

    meta = struct(InternalApi.Projecthub.Project.Metadata, Keyword.merge(meta_def, meta))

    spec_def = [
      repository: %InternalApi.Projecthub.Project.Spec.Repository{
        url: "git@github.com:test/test.git",
        run_on: [
          InternalApi.Projecthub.Project.Spec.Repository.RunType.value(:TAGS),
          InternalApi.Projecthub.Project.Spec.Repository.RunType.value(:FORKED_PULL_REQUESTS)
        ],
        forked_pull_requests: %InternalApi.Projecthub.Project.Spec.Repository.ForkedPullRequests{
          allowed_secrets: ["secret-1", "secret-2"]
        },
        whitelist: %InternalApi.Projecthub.Project.Spec.Repository.Whitelist{
          branches: [],
          tags: ["/v.*/", "foo"]
        },
        pipeline_file: ".semaphore/semaphore.yml"
      },
      public: false
    ]

    spec = struct(InternalApi.Projecthub.Project.Spec, Keyword.merge(spec_def, spec))

    %InternalApi.Projecthub.Project{metadata: meta, spec: spec}
  end

  def pipeline(params \\ []) do
    alias InternalApi.Plumber.Pipeline

    defaults = [
      ppl_id: "12345678-1234-5678-0000-010101010101",
      project_id: "12345678-1234-5678-0000-010101010101",
      branch_name: "master",
      name: "Pipeline Name",
      hook_id: "12345678-1234-5678-0000-010101010101",
      created_at: %Google.Protobuf.Timestamp{seconds: 1_522_754_000},
      running_at: %Google.Protobuf.Timestamp{seconds: 1_522_754_100},
      pending_at: %Google.Protobuf.Timestamp{seconds: 0},
      queuing_at: %Google.Protobuf.Timestamp{seconds: 0},
      stopping_at: %Google.Protobuf.Timestamp{seconds: 0},
      done_at: %Google.Protobuf.Timestamp{seconds: 1_522_754_220},
      state: Pipeline.State.value(:DONE),
      result: Pipeline.Result.value(:PASSED),
      wf_id: "12345678-1234-5678-0000-010101010101",
      working_directory: ".semaphore",
      yaml_file_name: "semaphore.yml"
    ]

    struct(Pipeline, Keyword.merge(defaults, params))
  end
end
