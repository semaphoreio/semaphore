defmodule Zebra.Neighbours.RequestsTest do
  @moduledoc """
  The exact requests to other services, and how long each of them may take.
  """
  use Zebra.DataCase

  alias Support.{Neighbours, RawService}

  # An agent for the call that occupies one
  @answer <<18, 7, 10, 5, "agent">>

  @requests [
    {:machines, "ListMachines", "", "3S"},
    {:org_machines, "ListOrganizationMachines", "0A036F7267", "3S"},
    {:features, "ListFeatures", "", "3S"},
    {:org_features, "ListOrganizationFeatures", "0A036F7267", "3S"},
    {:organization, "Describe", "0A036F7267", "30S"},
    {:quotas, "Describe", "0A036F7267", "3S"},
    {:project, "Describe", "0A0B22036F72672A0475736572120770726F6A656374", "30S"},
    {:project_by_name, "Describe", "0A0B22036F72672A04757365721A0A6D792070726F6A656374", "30S"},
    {:repository, "Describe", "0A0A7265706F7369746F72791001", "30S"},
    {:hook, "Describe", "0A04686F6F6B", "30S"},
    {:cache, "Describe", "0A056361636865", "30S"},
    {:secrets, "CheckoutMany",
     "0A330A067631626574611A24612072616E646F6D20696422036F7267121B0A036A6F621A08776F726B666C6F772204686F6F6B3204757365721A03617773220770726F6A6563742A06746172676574",
     "30S"},
    {:secret_settings, "DescribeMany",
     "0A330A067631626574611A24612072616E646F6D20696422036F72671A03617773220770726F6A6563742A06746172676574",
     "30S"},
    {:identity_token, "GenerateOpenIDConnectToken",
     "0A036F72671080A3051A3F6F72673A61636D653A70726F6A6563743A70726F6A6563743A7265706F3A6170703A7265665F747970653A3A7265663A726566732F68656164732F6D61696E220770726F6A6563743A036A6F6242036170705A0F726566732F68656164732F6D61696E7A0461636D6582010C706970656C696E655F6A6F629A0107613A662D693A66A2010A6D792070726F6A656374",
     "30S"},
    {:artifact_token, "GenerateToken",
     "0A0573746F726512036A6F621A08776F726B666C6F77220770726F6A656374", "5S"},
    {:log_token, "GenerateToken", "0A036A6F621001", "30S"},
    {:target, "Verify", "0A067461726765741204757365721802220137", "30S"},
    {:projects, "ListAccessibleProjects", "0A047573657212036F7267", "30S"},
    {:permissions, "ListUserPermissions", "0A047573657212036F72671A0770726F6A656374", "30S"},
    {:occupy, "OccupyAgent",
     "0A036A6F62121B0A0D65312D7374616E646172642D32120A7562756E747532323034", "30S"},
    {:release, "ReleaseAgent", "0A056167656E74", "30S"},
    {:agent_types, "List", "0A036F7267", "10S"},
    {:occupy_self_hosted, "OccupyAgent", "0A036F726712036A6F621A0873312D6C6F63616C", "30S"},
    {:release_self_hosted, "ReleaseAgent", "0A036F7267120873312D6C6F63616C1A036A6F62", "30S"},
    {:stop_self_hosted, "StopJob", "0A036F7267120873312D6C6F63616C1A036A6F62", "30S"}
  ]

  for {call, method, request, limit} <- @requests do
    test "#{call}" do
      Neighbours.use_address(RawService.start(fn _name, _request -> {:ok, @answer} end))
      catch_everything(fn -> Neighbours.call(unquote(call)) end)

      assert_receive {:request, unquote(method), request, headers}
      assert request |> without_random_id() |> Base.encode16() == unquote(request)
      assert milliseconds(headers["grpc-timeout"]) == milliseconds(unquote(limit))
      assert headers["content-type"] in ["application/grpc", "application/grpc+proto"]
      refute_receive {:request, _, _, _}, 20
    end
  end

  # A client can write the same time in more than one unit
  defp milliseconds(limit) do
    case Integer.parse(limit) do
      {number, "S"} -> number * 1000
      {number, "m"} -> number
    end
  end

  defp without_random_id(request) do
    String.replace(request, ~r/[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}/, "a random id")
  end

  # An empty answer isn't enough for all of them. Here only the request counts.
  defp catch_everything(fun) do
    fun.()
  rescue
    _error -> :ok
  catch
    :exit, _reason -> :ok
  end
end
