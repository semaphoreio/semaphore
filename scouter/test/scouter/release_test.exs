defmodule Scouter.ReleaseTest do
  use ExUnit.Case, async: false

  import ExUnit.CaptureIO

  @moduletag :integration

  setup do
    repo_config = Application.fetch_env!(:scouter, Scouter.Repo)
    migrations_path = Application.fetch_env!(:scouter, :migrations_path)

    database = "scouter_release_test_" <> String.replace(Ecto.UUID.generate(), "-", "")

    config =
      repo_config
      |> Keyword.delete(:pool)
      |> Keyword.put(:database, database)

    :down = Ecto.Adapters.Postgres.storage_status(config)
    :ok = Supervisor.terminate_child(Scouter.Supervisor, Scouter.Repo)

    Application.put_env(:scouter, Scouter.Repo, config)

    Application.put_env(
      :scouter,
      :migrations_path,
      Application.app_dir(:scouter, "priv/repo/migrations")
    )

    # Every run loads the migration file again and defines its module again.
    compiler_options = Code.compiler_options(ignore_module_conflict: true)

    on_exit(fn ->
      Code.compiler_options(compiler_options)
      Application.put_env(:scouter, Scouter.Repo, repo_config)
      Application.put_env(:scouter, :migrations_path, migrations_path)
      {:ok, _} = Supervisor.restart_child(Scouter.Supervisor, Scouter.Repo)
      Ecto.Adapters.SQL.Sandbox.mode(Scouter.Repo, :manual)
      :ok = Ecto.Adapters.Postgres.storage_down(config)
    end)

    [config: config]
  end

  test "the first start creates the database, and the next one changes nothing", context do
    assert capture_io(fn -> Scouter.Release.migrate() end) ==
             "Create Scouter.Repo database if it doesn't exist\nDatabase created!\n"

    query!(context.config, """
    INSERT INTO events (id, user_id, event_id, inserted_at, updated_at)
    VALUES ('00000000-0000-0000-0000-000000000001', 'user', 'event', now(), now())
    """)

    snapshot = snapshot(context.config)
    assert [[20_241_105_125_553, _inserted_at]] = snapshot.migrations
    assert [_event] = snapshot.events

    assert capture_io(fn -> Scouter.Release.migrate() end) ==
             "Create Scouter.Repo database if it doesn't exist\n" <>
               "Database already exists, skipping creation...\n"

    assert snapshot(context.config) == snapshot
  end

  test "the schema has the expected columns and indexes", context do
    capture_io(fn -> Scouter.Release.migrate() end)

    assert snapshot(context.config).columns == [
             ["id", "uuid", nil, "NO", nil],
             ["organization_id", "character varying", 255, "NO", "''::character varying"],
             ["project_id", "character varying", 255, "NO", "''::character varying"],
             ["user_id", "character varying", 255, "NO", "''::character varying"],
             ["event_id", "character varying", 255, "NO", nil],
             ["inserted_at", "timestamp without time zone", nil, "NO", nil],
             ["updated_at", "timestamp without time zone", nil, "NO", nil]
           ]

    assert snapshot(context.config).indexes == [
             "events_organization_id_index",
             "events_organization_id_project_id_user_id_event_id_index",
             "events_organization_id_project_id_user_id_index",
             "events_organization_id_user_id_index",
             "events_pkey",
             "events_user_id_index"
           ]
  end

  defp snapshot(config) do
    %{
      migrations: query!(config, "SELECT version, inserted_at FROM schema_migrations"),
      events: query!(config, "SELECT * FROM events"),
      columns:
        query!(config, """
        SELECT column_name, data_type, character_maximum_length, is_nullable, column_default
        FROM information_schema.columns
        WHERE table_name = 'events' ORDER BY ordinal_position
        """),
      indexes:
        config
        |> query!("SELECT indexname FROM pg_indexes WHERE tablename = 'events'")
        |> List.flatten()
        |> Enum.sort()
    }
  end

  defp query!(config, statement) do
    {:ok, pid} = Postgrex.start_link(config)
    %{rows: rows} = Postgrex.query!(pid, statement, [])
    GenServer.stop(pid)
    rows
  end
end
