defmodule PipelinesAPI.ApplicationTest do
  use ExUnit.Case, async: true

  test "the web server starts last, so it stops before the caches that a request needs" do
    # A supervisor lists what it started last first, and stops it first.
    [{first_to_stop, _pid, _type, _modules} | others] =
      Supervisor.which_children(PipelinesAPI.Supervisor)

    assert {:ranch_embedded_sup, PipelinesAPI.Router.HTTP} = first_to_stop

    for cache <- [:feature_provider_cache, :project_api_cache],
        do: assert(List.keymember?(others, cache, 0))
  end
end
