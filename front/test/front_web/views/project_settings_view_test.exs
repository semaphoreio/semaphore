defmodule FrontWeb.ProjectSettingsViewTest do
  use FrontWeb.ConnCase

  alias FrontWeb.ProjectSettingsView

  defp render_owner_info(integration_type, token, owner_id \\ "owner", user_id \\ "viewer") do
    conn = build_conn() |> Plug.Conn.assign(:user_id, user_id)

    Phoenix.View.render_to_string(ProjectSettingsView, "repository/_project_owner_info.html",
      conn: conn,
      project: %{id: "p1", name: "proj", integration_type: integration_type},
      project_token: token,
      project_owner: %{id: owner_id, name: "Owner", avatar_url: "a.png"}
    )
  end

  @invalid %{valid: false, scope: :FULL_CONNECTION}
  @invalid_public %{valid: false, scope: :ONLY_PUBLIC}

  describe "repository_provider_name/1" do
    test "names the provider" do
      assert ProjectSettingsView.repository_provider_name(%{integration_type: :BITBUCKET}) ==
               "Bitbucket"

      assert ProjectSettingsView.repository_provider_name(%{integration_type: :GITLAB}) ==
               "GitLab"

      assert ProjectSettingsView.repository_provider_name(%{integration_type: :GITHUB_OAUTH_TOKEN}) ==
               "GitHub"
    end
  end

  describe "_project_owner_info with a broken token" do
    test "bitbucket, viewer is the owner: no GitHub mention" do
      html = render_owner_info(:BITBUCKET, @invalid, "u", "u")
      assert html =~ "revoked the access for Semaphore on Bitbucket"
      assert html =~ "between Semaphore and Bitbucket"
      refute html =~ "GitHub"
    end

    test "bitbucket, viewer is not the owner: no GitHub mention" do
      html = render_owner_info(:BITBUCKET, @invalid_public)
      assert html =~ "Bitbucket"
      refute html =~ "GitHub"
    end

    test "github oauth token keeps GitHub wording" do
      html = render_owner_info(:GITHUB_OAUTH_TOKEN, @invalid, "u", "u")
      assert html =~ "revoked the access for Semaphore on GitHub"

      html = render_owner_info(:GITHUB_OAUTH_TOKEN, @invalid_public, "u", "u")
      assert html =~ "revoked the access to private repositories for Semaphore on GitHub"
    end
  end

  describe "_project_owner_info, non-owner viewer, full-scope broken token" do
    test "bitbucket: does not claim the owner left the organization" do
      html = render_owner_info(:BITBUCKET, @invalid)
      refute html =~ "no longer with your organization"
      refute html =~ "GitHub"
      assert html =~ "connection between Semaphore and Bitbucket"
      assert html =~ "grant access again"
      assert html =~ "Contact Us"
    end

    test "gitlab: provider name is GitLab" do
      html = render_owner_info(:GITLAB, @invalid)
      refute html =~ "no longer with your organization"
      assert html =~ "GitLab"
    end

    test "github oauth token keeps the original wording" do
      html = render_owner_info(:GITHUB_OAUTH_TOKEN, @invalid)
      assert html =~ "is no longer with your organization"
      assert html =~ "between Semaphore and GitHub"
    end
  end

  test "valid token renders no connection issue" do
    html = render_owner_info(:BITBUCKET, %{valid: true, scope: :FULL_CONNECTION}, "u", "u")
    refute html =~ "connection issue"
  end
end
