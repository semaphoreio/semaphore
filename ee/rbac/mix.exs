defmodule Rbac.MixProject do
  use Mix.Project

  def project do
    [
      app: :rbac,
      version: "0.1.0",
      elixir: "~> 1.20",
      elixirc_paths: elixirc_paths(Mix.env()),
      start_permanent: Mix.env() == :prod,
      # not a test file by its name, `mix test` would warn about it
      test_ignore_filters: ["test/rbac/workers/refresh_project_access.exs"],
      deps: deps()
    ]
  end

  # Run "mix help compile.app" to learn about applications.
  def application do
    [
      mod: {Rbac.Application, []},
      extra_applications: [:logger, :ssl]
    ]
  end

  # Run "mix help deps" to learn about dependencies.
  defp deps do
    [
      # grpc_mock still asks for grpc 0.x
      {:grpc, "~> 1.1", override: true},
      {:grpc_server, "~> 1.1"},
      {:gun, "~> 2.7.0"},
      {:grpc_mock, github: "renderedtext/grpc-mock", branch: "grpc08", only: [:dev, :test]},
      {:protobuf, "~> 0.17.1"},
      {:mix_test_watch, "~> 1.4", only: :dev},
      {:watchman, github: "renderedtext/ex-watchman"},
      {:postgrex, "~> 0.23.1"},
      {:ecto_sql, "~> 3.14.0"},
      {:mock, "~> 0.3.8", only: :test},
      {:jason, "~> 1.4.4"},
      {:junit_formatter, "~> 3.4", only: [:test]},
      {:util, github: "renderedtext/elixir-util"},
      {:mox, "~> 1.2.0", only: [:dev, :test]},
      {:credo, "~> 1.7.19", only: [:dev, :test], runtime: false},
      {:yaml_elixir, "~> 2.13"},
      {:jose, "~> 1.11.13"},
      {:esaml, git: "https://github.com/handnot2/esaml", tag: "v4.2.0"},
      {:plug_cowboy, "~> 2.8.1"},
      {:plug, "~> 1.21.0"},
      # esaml asks for cowboy 2.6.0 exactly
      {:cowboy, "~> 2.21.0", override: true},
      {:cowlib, "~> 2.22.0"},
      {:sentry, "~> 10.8"},
      {:x509, "~> 0.9.2"},
      {:httpoison, "~> 2.2", only: :test},
      {:hackney, "~> 1.24", override: true},
      {:plug_rails_cookie_session_store, "~> 2.0"},
      {:tackle, github: "renderedtext/ex-tackle", tag: "v0.4.1"},
      # ex-tackle still asks for amqp 3.x
      {:amqp, "~> 4.1.1", override: true},
      {:amqp_client, "~> 4.2.1"},
      {:ex_marshal,
       github: "renderedtext/ex_marshal", ref: "b729808efefb6c61e53b6de13c79c28e2594e97a"},
      # ex_marshal still asks for decimal 2.x
      {:decimal, "~> 3.2", override: true},
      {:openid_connect,
       github: "firezone/openid_connect", ref: "dee689382699fce7a6ca70084ccbc8bc351d3246"},
      {:tesla, "~> 1.20"},
      {:castore, "~> 1.0"},
      {:argon2_elixir, "~> 4.0"},
      {:wormhole, "~> 2.3"},
      {:gen_retry, "~> 1.4.0"}
    ]
  end

  defp elixirc_paths(:prod), do: ["lib"]
  defp elixirc_paths(_), do: ["lib", "test/support"]
end
