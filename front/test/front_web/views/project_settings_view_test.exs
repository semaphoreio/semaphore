defmodule FrontWeb.ProjectSettingsViewTest do
  use FrontWeb.ConnCase

  alias FrontWeb.ProjectSettingsView

  describe "artifacts.html" do
    test "encodes retention policy selectors in the page config" do
      html =
        Phoenix.View.render_to_string(ProjectSettingsView, "artifacts.html",
          conn: build_conn(),
          permissions: %{},
          project: %{name: "proj"},
          artifact_retention_policies: %{
            project: [%{selector: "<b>x</b>", age: 86_400}]
          }
        )

      assert html =~
               ~s|"selector":"\\u003Cb\\u003Ex\\u003C/b\\u003E"|

      refute html =~ "<b>x</b>"
    end
  end
end
