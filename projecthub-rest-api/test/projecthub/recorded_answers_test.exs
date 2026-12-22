defmodule Projecthub.RecordedAnswersTest do
  @moduledoc """
  Compares answers and outgoing gRPC requests with recorded ones, byte by byte.

  The recording comes from the release image and holds, for each case, the HTTP request,
  the bytes that the other services answered, the bytes that were sent to them, and the
  HTTP answer. A new library or toolchain version must not change any of them.

  When an answer or a request changes on purpose, this test and its recording have done
  their work: remove both.
  """

  use ExUnit.Case

  alias InternalApi.Projecthub, as: PH
  alias InternalApi.RBAC
  alias Support.FakeServices.{ProjectService, RbacService}

  @port Application.compile_env!(:projecthub, :http_port)
  @recording __DIR__
             |> Path.join("../fixtures/recorded_answers.json")
             |> File.read!()
             |> Jason.decode!()

  @calls [
    {"List", ProjectService, :list, PH.ListRequest, PH.ListResponse},
    {"Describe", ProjectService, :describe, PH.DescribeRequest, PH.DescribeResponse},
    {"Create", ProjectService, :create, PH.CreateRequest, PH.CreateResponse},
    {"Update", ProjectService, :update, PH.UpdateRequest, PH.UpdateResponse},
    {"Destroy", ProjectService, :destroy, PH.DestroyRequest, PH.DestroyResponse},
    {"ListUserPermissions", RbacService, :list_user_permissions, RBAC.ListUserPermissionsRequest,
     RBAC.ListUserPermissionsResponse},
    {"ListAccessibleProjects", RbacService, :list_accessible_projects,
     RBAC.ListAccessibleProjectsRequest, RBAC.ListAccessibleProjectsResponse}
  ]

  setup_all do
    page_size = Application.fetch_env!(:projecthub, :projects_page_size)
    Application.put_env(:projecthub, :projects_page_size, 500)
    on_exit(fn -> Application.put_env(:projecthub, :projects_page_size, page_size) end)
    :ok
  end

  setup do
    FunRegistry.clear!()
    Cachex.clear(:auth_cache)
    :ok
  end

  for recorded <- @recording["cases"] do
    @recorded recorded
    @tag capture_log: true
    test recorded["id"] do
      recorded = @recorded
      answer_with(recorded["calls"])

      {:ok, response} =
        HTTPoison.request(
          recorded["method"],
          "http://localhost:#{@port}#{recorded["path"]}",
          recorded["body"] || "",
          recorded["headers"]
        )

      assert response.status_code == recorded["status"]
      assert answer_headers(response) == recorded["answer_headers"]
      assert_same("answer", response.body, text(recorded["answer"]))

      expected = Enum.map(recorded["calls"], &{&1["call"], text(&1["request"])})
      sent = sent_requests()

      assert Enum.map(sent, &elem(&1, 0)) == Enum.map(expected, &elem(&1, 0))

      for {{name, sent}, {name, expected}} <- Enum.zip(sent, expected) do
        assert_same("#{name} request", sent, expected)
      end
    end
  end

  # With a message of its own, because the difference of two long texts takes too much memory.
  defp assert_same(what, value, expected) do
    assert value == expected, "the #{what} differs\n  now:      #{value}\n  recorded: #{expected}"
  end

  # Not in the test context: ExUnit copies the context into the result of every test.
  defp text(key), do: Map.fetch!(@recording["texts"], key)

  defp answer_with(calls) do
    test = self()

    for {name, service, function, request, response} <- @calls do
      FunRegistry.set!(service, function, fn message, _stream ->
        send(test, {:sent, name, message |> request.encode() |> Base.encode16(case: :lower)})

        case Enum.find(calls, &(&1["call"] == name)) do
          %{"response" => key} ->
            key |> text() |> Base.decode16!(case: :lower) |> response.decode()

          _error_or_unexpected ->
            raise GRPC.RPCError, status: :unavailable, message: "unavailable"
        end
      end)
    end
  end

  defp sent_requests do
    receive do
      {:sent, name, bytes} -> [{name, bytes} | sent_requests()]
    after
      0 -> []
    end
  end

  defp answer_headers(response) do
    for {name, value} <- response.headers, name not in ["date", "connection"], into: %{} do
      {name, value}
    end
  end
end
