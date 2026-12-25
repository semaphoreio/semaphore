defmodule Rbac.ServiceCallsTest do
  @moduledoc """
  Calls to other services: what they return when the other side misbehaves, and that nothing of
  a connection stays behind.
  """

  use Rbac.RepoCase

  import ExUnit.CaptureLog

  alias InternalApi.Organization
  alias InternalApi.Projecthub
  alias InternalApi.Repository
  alias InternalApi.ResponseStatus
  alias Rbac.Api

  @port 50_052

  setup do
    names = [
      :organization_grpc_endpoint,
      :projecthub_grpc_endpoint,
      :repositoryhub_grpc_endpoint
    ]

    endpoints = Enum.map(names, &{&1, Application.fetch_env!(:rbac, &1)})
    on_exit(fn -> Application.put_all_env(rbac: endpoints) end)

    assert eventually(fn -> connections() == 0 end)
    {:ok, use_endpoint: fn new -> Application.put_all_env(rbac: Enum.map(names, &{&1, new})) end}
  end

  describe "organizations" do
    test "are found by id or by name" do
      organization = %Organization.Organization{org_id: "o", org_username: "n"}
      answer = %Organization.DescribeResponse{status: status(:OK), organization: organization}

      GrpcMock.stub(OrganizationMock, :describe, fn %{org_id: "o", org_username: ""}, _ ->
        answer
      end)

      assert Api.Organization.find_by_id("o") == {:ok, organization}

      GrpcMock.stub(OrganizationMock, :describe, fn %{org_id: "", org_username: "n"}, _ ->
        answer
      end)

      assert Api.Organization.find_by_username("n") == {:ok, organization}
    end

    test "every failed call is an organization that isn't found" do
      for code <- 1..16 do
        GrpcMock.stub(OrganizationMock, :describe, failing(code))
        assert {code, Api.Organization.find_by_id("o")} == {code, {:error, :not_found}}
      end

      # An answer that says "no" is an exception.
      refused = %Organization.DescribeResponse{status: status(:BAD_PARAM)}
      GrpcMock.stub(OrganizationMock, :describe, fn _, _ -> refused end)
      assert_raise CaseClauseError, fn -> Api.Organization.find_by_id("o") end
    end

    # The service reads an organization, changes one list, and sends all of it back. A field
    # that was added later must come back too.
    test "are sent back with every field that was read" do
      test = self()

      organization = %Organization.Organization{
        org_id: "o",
        org_username: "n",
        name: "Žar",
        created_at: %Google.Protobuf.Timestamp{seconds: 1, nanos: 2},
        suspended: true,
        restricted: true,
        ip_allow_list: ["1.2.3.4", "", " 5.6.7.8 "],
        allowed_id_providers: ["api_token", "github"],
        settings: [%Organization.OrganizationSetting{key: "k", value: ""}],
        __unknown_fields__: [{90, 2, "later"}, {91, 0, 300}]
      }

      GrpcMock.stub(OrganizationMock, :describe, fn _, _ ->
        %Organization.DescribeResponse{status: status(:OK), organization: organization}
      end)

      GrpcMock.stub(OrganizationMock, :update, fn request, _ ->
        send(test, {:update, request})
        %Organization.UpdateResponse{organization: request.organization}
      end)

      certificate = Support.Okta.Saml.SignedResponse.read("test_cert.crt")
      [org, user] = [Ecto.UUID.generate(), Ecto.UUID.generate()]

      assert {:ok, _} =
               Rbac.Okta.Integration.create_or_update(org, user, "s", "i", certificate, false)

      assert_receive {:update, %{organization: sent}}
      expected = %{organization | allowed_id_providers: ["api_token", "github", "okta"]}
      assert Protobuf.encode(sent) == Protobuf.encode(expected)
      assert Protobuf.encode(sent) =~ "later"
    end

    test "an update that fails returns the error" do
      message = "it's 100% wrong"

      GrpcMock.stub(OrganizationMock, :update, fn _, _ ->
        raise GRPC.RPCError, status: :invalid_argument, message: message
      end)

      assert {:error, %GRPC.RPCError{status: 3, message: ^message}} =
               Api.Organization.update(%Organization.Organization{org_id: "o"})
    end

    test "the log has the request and the answer, without details of the library" do
      GrpcMock.stub(OrganizationMock, :describe, fn _, _ ->
        %Organization.DescribeResponse{
          status: status(:OK),
          organization: %Organization.Organization{org_id: "o", name: "Žar"}
        }
      end)

      log = capture_log(fn -> Api.Organization.find_by_id("o") end)

      assert log =~ "request: %InternalApi.Organization.DescribeRequest{org_id: \"o\""
      assert log =~ "response: {:ok, %InternalApi.Organization.DescribeResponse{status: "
      assert log =~ ~s(name: "Žar")
      refute log =~ "__protobuf__"
    end

    test "the log of a refused change has the status and the text of the error" do
      GrpcMock.stub(OrganizationMock, :update, fn _, _ ->
        raise GRPC.RPCError, status: :invalid_argument, message: "no"
      end)

      organization = %Organization.Organization{org_id: "o"}
      log = capture_log(fn -> Api.Organization.update(organization) end)

      assert log =~ ~s(response: {:error, %GRPC.RPCError{status: 3, message: "no"}})
    end
  end

  describe "projects" do
    test "an answer, and no project for everything else" do
      answer = %Projecthub.DescribeResponse{
        metadata: Support.Factories.response_meta(),
        project: Support.Factories.project()
      }

      GrpcMock.stub(ProjecthubMock, :describe, fn %{id: "p", metadata: %{org_id: ""}}, _ ->
        answer
      end)

      assert Api.Project.fetch("p") == answer

      for code <- [:NOT_FOUND, :FAILED_PRECONDITION] do
        refused = %{answer | metadata: Support.Factories.response_meta(code)}
        GrpcMock.stub(ProjecthubMock, :describe, fn _, _ -> refused end)
        assert {code, Api.Project.fetch("p")} == {code, nil}
      end

      for code <- 1..16 do
        GrpcMock.stub(ProjecthubMock, :describe, failing(code))
        assert {code, Api.Project.fetch("p")} == {code, nil}
      end
    end
  end

  describe "collaborators" do
    test "all pages, in their order" do
      GrpcMock.stub(RepositoryMock, :list_collaborators, fn request, _ ->
        assert request.repository_id == "r"
        page = if request.page_token == "", do: 1, else: String.to_integer(request.page_token)

        %Repository.ListCollaboratorsResponse{
          next_page_token: if(page < 3, do: "#{page + 1}", else: ""),
          collaborators: [
            %Repository.Collaborator{id: "#{page}", login: "a", permission: :ADMIN},
            %Repository.Collaborator{id: "#{page}", login: "w", permission: :WRITE},
            %Repository.Collaborator{id: "#{page}", login: "r", permission: :READ},
            %Repository.Collaborator{id: "#{page}", login: "n", permission: 9}
          ]
        }
      end)

      expected =
        for page <- 1..3,
            {login, admin, push} <- [
              {"a", true, true},
              {"w", false, true},
              {"r", false, false},
              {"n", false, false}
            ] do
          permissions = %{"admin" => admin, "push" => push, "pull" => true}
          %{"id" => "#{page}", "login" => login, "permissions" => permissions}
        end

      assert Api.Repository.fetch_collaborators("r") == {:ok, expected}
    end

    # The collaborators of a project are replaced by this list, so a failure is never a list.
    test "the result for every status" do
      for code <- 1..16 do
        GrpcMock.stub(RepositoryMock, :list_collaborators, failing(code))
        result = Api.Repository.fetch_collaborators("r")

        case code do
          2 -> assert result == {:error, "no #{code}"}
          code when code in [5, 9] -> assert result == {:skip, "no #{code}"}
          _ -> assert {:error, %GRPC.RPCError{status: ^code, message: _}} = result
        end
      end
    end

    test "a page that fails fails the whole list" do
      GrpcMock.stub(RepositoryMock, :list_collaborators, fn request, _ ->
        if request.page_token != "", do: raise(GRPC.RPCError, status: 14, message: "down")

        %Repository.ListCollaboratorsResponse{
          next_page_token: "2",
          collaborators: [%Repository.Collaborator{id: "1"}]
        }
      end)

      assert {:error, _} = Api.Repository.fetch_collaborators("r")
    end
  end

  test "a service that closes the connection instead of an answer", %{use_endpoint: endpoint} do
    endpoint.("localhost:#{closing_service()}")
    started = System.monotonic_time(:millisecond)

    assert Api.Organization.find_by_id("o") == {:error, :not_found}
    assert {:error, _} = Api.Organization.update(%Organization.Organization{org_id: "o"})
    assert Api.Project.fetch("p") == nil
    assert {:error, _} = Api.Repository.fetch_collaborators("r")

    assert System.monotonic_time(:millisecond) - started < 5_000
  end

  test "a service that can't be reached", %{use_endpoint: endpoint} do
    endpoint.("localhost:1")

    [
      fn -> Api.Organization.find_by_id("o") end,
      fn -> Api.Organization.update(%Organization.Organization{org_id: "o"}) end,
      fn -> Api.Project.fetch("p") end,
      fn -> Api.Repository.fetch_collaborators("r") end
    ]
    |> Enum.map(&Task.async(fn -> assert_raise MatchError, &1 end))
    |> Task.await_many(10_000)
  end

  test "no connection is left after the caller ended" do
    GrpcMock.stub(ProjecthubMock, :describe, failing(14))
    GrpcMock.stub(RepositoryMock, :list_collaborators, %Repository.ListCollaboratorsResponse{})

    before = length(Process.list())

    for _ <- 1..10 do
      1..5
      |> Enum.flat_map(fn _ ->
        [
          Task.async(fn -> Api.Project.fetch("p") end),
          Task.async(fn -> Api.Repository.fetch_collaborators("r") end)
        ]
      end)
      |> Task.await_many(10_000)
    end

    assert eventually(fn -> connections() == 0 end)
    assert eventually(fn -> length(Process.list()) <= before + 5 end)
  end

  # The connection must not depend on the end of the process that made the call.
  test "no connection is left while the caller lives on" do
    GrpcMock.stub(ProjecthubMock, :describe, failing(5))
    GrpcMock.stub(OrganizationMock, :describe, failing(5))
    GrpcMock.stub(OrganizationMock, :update, failing(5))
    GrpcMock.stub(RepositoryMock, :list_collaborators, failing(5))

    for _ <- 1..10 do
      assert Api.Project.fetch("p") == nil
      assert Api.Organization.find_by_id("o") == {:error, :not_found}
      assert {:error, _} = Api.Organization.update(%Organization.Organization{org_id: "o"})
      assert {:skip, _} = Api.Repository.fetch_collaborators("r")
    end

    assert eventually(fn -> connections() == 0 end)
  end

  test "no connection is left when the caller is killed at any moment of a call" do
    GrpcMock.stub(OrganizationMock, :describe, fn _, _ ->
      Process.sleep(5)
      %Organization.DescribeResponse{status: status(:OK)}
    end)

    for delay <- 0..199 do
      caller = spawn(fn -> Api.Organization.find_by_id("o") end)
      Process.sleep(rem(delay, 12))
      Process.exit(caller, :kill)
    end

    assert eventually(fn -> connections() == 0 end)
  end

  defp status(code), do: %ResponseStatus{code: code}

  defp failing(code) do
    fn _, _ -> raise GRPC.RPCError, status: code, message: "no #{code}" end
  end

  # Open sockets to the other service. It runs in the same VM, so only the calling side counts.
  defp connections do
    Enum.count(Port.list(), &match?({:ok, {_, @port}}, :inet.peername(&1)))
  end

  # Accepts connections, and closes each one when a request arrives.
  defp closing_service do
    {:ok, listener} = :gen_tcp.listen(0, [:binary, active: false, reuseaddr: true])
    {:ok, port} = :inet.port(listener)
    start_supervised!({Task, fn -> accept_and_close(listener) end})
    port
  end

  defp accept_and_close(listener) do
    {:ok, socket} = :gen_tcp.accept(listener)
    empty_settings = <<0::24, 4, 0, 0::32>>
    :ok = :gen_tcp.send(socket, empty_settings)
    {:ok, "PRI * HTTP/2.0" <> _} = :gen_tcp.recv(socket, 24)
    read_until_headers(socket)
    :gen_tcp.close(socket)
    accept_and_close(listener)
  end

  # A request starts with a headers frame, which is type 1.
  defp read_until_headers(socket) do
    {:ok, <<size::24, type, _flags, _stream::32>>} = :gen_tcp.recv(socket, 9)
    if size > 0, do: {:ok, _} = :gen_tcp.recv(socket, size)
    if type != 1, do: read_until_headers(socket)
  end

  defp eventually(check, attempts \\ 60) do
    cond do
      check.() -> true
      attempts == 0 -> false
      true -> Process.sleep(50) && eventually(check, attempts - 1)
    end
  end
end
