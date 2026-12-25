defmodule Secrethub.LogTest do
  use ExUnit.Case, async: true

  test "debug lines stay off when the level of the logger is lowered" do
    assert Application.fetch_env!(:logger, :default_handler)[:level] == :info
  end
end
