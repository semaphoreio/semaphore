defmodule FrontWeb.OrganizationOktaViewTest do
  use ExUnit.Case, async: true

  alias FrontWeb.OrganizationOktaView

  describe "json_encode/1" do
    test "encodes group names in the page config" do
      json = OrganizationOktaView.json_encode(%{groups: [%{name: "<b>x</b>"}]})

      assert json ==
               ~s|{"groups":[{"name":"\\u003Cb\\u003Ex\\u003C/b\\u003E"}]}|
    end
  end
end
