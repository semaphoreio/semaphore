defmodule RepositoryHub.Server.LogLinesTest do
  @moduledoc """
  What a call leaves in the log: the name of the action as it is written in the code, and
  nothing but failures for the ones that are called all the time.
  """

  use RepositoryHub.ServerActionCase, async: false

  import ExUnit.CaptureLog

  alias InternalApi.Repository.RepositoryService
  alias RepositoryHub.RepositoryModelFactory

  @quiet ~w(Describe DescribeMany List GetFile GetSshKey ListAccessibleRepositories ListCollaborators
            CheckDeployKey CheckWebhook DescribeRemoteRepository)a

  setup do
    level = Logger.level()
    Logger.configure(level: :info)
    on_exit(fn -> Logger.configure(level: level) end)

    {:ok, channel} = GRPC.Stub.connect("localhost:50051")
    on_exit(fn -> GRPC.Stub.disconnect(channel) end)

    %{channel: channel}
  end

  for {name, {request, _stream?}, _response, _options} <- RepositoryService.Service.__rpc_calls__() do
    action = name |> to_string() |> Macro.underscore()

    if name in @quiet do
      test "#{name} is logged only when it fails", %{channel: channel} do
        {result, log} = call(channel, unquote(action), struct(unquote(request)))

        refute log =~ "[info] #{unquote(action)} %"
        assert log =~ "❌ #{unquote(action)} %" == match?({:error, _error}, result)
        refute log =~ "#{unquote(name)} %"
      end
    else
      test "#{name} is logged", %{channel: channel} do
        {_result, log} = call(channel, unquote(action), struct(unquote(request)))

        assert log =~ "[info] #{unquote(action)} %#{inspect(unquote(request))}{"
        refute log =~ "#{unquote(name)} %"
      end
    end
  end

  test "a call that succeeds", %{channel: channel} do
    {:ok, repository} = RepositoryModelFactory.create_repository()

    request = %InternalApi.Repository.DescribeRequest{repository_id: repository.id}
    assert {{:ok, _response}, ""} = call(channel, "describe", request)

    request = %InternalApi.Repository.VerifyWebhookSignatureRequest{
      organization_id: Ecto.UUID.generate(),
      repository_id: repository.id
    }

    assert {{:ok, _response}, log} = call(channel, "verify_webhook_signature", request)
    assert log =~ ~r/\[info\] ✅ verify_webhook_signature in \d+(ms|µs)/
  end

  defp call(channel, action, request) do
    with_log(fn -> apply(RepositoryService.Stub, String.to_existing_atom(action), [channel, request]) end)
  end
end
