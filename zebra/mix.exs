defmodule Zebra.Mixfile do
  use Mix.Project

  def project do
    [
      app: :zebra,
      version: "0.0.1",
      elixir: "~> 1.20",
      elixirc_paths: elixirc_paths(Mix.env()),
      start_permanent: Mix.env() == :prod,
      aliases: aliases(),
      deps: deps(),
      # The name of this file doesn't end in _test.exs, so it isn't part of the suite
      test_ignore_filters: [~r"/agent/hosted_agent\.exs$"]
    ]
  end

  # Configuration for the OTP application.
  #
  # Type `mix help compile.app` for more information.
  def application do
    [
      mod: {Zebra.Application, []},
      extra_applications: [:logger, :runtime_tools]
    ]
  end

  # Specifies which paths to compile per environment.
  defp elixirc_paths(:test), do: ["lib", "test/support"]
  defp elixirc_paths(:dev), do: ["lib", "test/support"]
  defp elixirc_paths(_), do: ["lib"]

  # Specifies your project dependencies.
  #
  # Type `mix help deps` for examples and options.
  defp deps do
    [
      # grpc_mock asks for grpc 0.x, but works with 1.1
      {:grpc, "~> 1.1.0", override: true},
      {:grpc_server, "~> 1.1.0"},
      {:mint, "~> 1.12"},
      {:protobuf, "~> 0.17.1"},
      {:grpc_mock, github: "renderedtext/grpc-mock", ref: "f91407c", only: [:dev, :test]},
      # paginator asks for plug_crypto 1, but works with 2
      {:plug_crypto, "~> 2.2.1", override: true},
      {:cowboy, "~> 2.21.0"},
      {:cowlib, "~> 2.22.0"},
      {:decimal, "~> 3.2", override: true},
      {:hackney, "~> 1.25.0"},
      {:quantum, "~> 3.5.3"},
      {:httpoison, "~> 1.8.2"},
      {:ecto, "~> 3.14.3"},
      {:ecto_sql, "~> 3.14.0"},
      {:postgrex, "~> 0.23.1"},
      {:timex, "~> 3.7.13"},
      {:tackle, github: "renderedtext/ex-tackle", tag: "v0.4.1"},
      # ex-tackle still asks for amqp 3
      {:amqp, "~> 4.1.1", override: true},
      {:amqp_client, "~> 4.2.1"},
      {:mock, "~> 0.3.9", only: :test},
      {:fun_registry, github: "renderedtext/fun-registry", ref: "1a00bee", only: [:dev, :test]},
      {:junit_formatter, "~> 3.4", only: [:test]},
      {:paginator, "~> 1.2.0"},
      {:poison, "~> 3.1"},
      {:joken, "~> 2.8"},
      {:watchman, github: "renderedtext/ex-watchman", ref: "9a13fb1"},
      {:wormhole, "~> 2.3"},
      {:uuid, "~> 1.1"},
      {:sentry, "~> 7.0"},
      {:logger_backends, "~> 1.0"},
      {:sentry_grpc, github: "renderedtext/sentry_grpc", ref: "83181aa"},
      {:jason, "~> 1.4.5"},
      {:cachex, "~> 3.6"},
      {:yaml_elixir, "~> 2.14"},
      {:mox, "~> 1.3", only: [:dev, :test]},
      {:feature_provider, path: "../feature_provider"},
      {:env_var_policy, path: "../env_var_policy"},
      {:credo, "~> 1.7.19", only: [:dev, :test], runtime: false}
    ]
  end

  # Aliases are shortcuts or tasks specific to the current project.
  # For example, to create, migrate and run the seeds file at once:
  #
  #     $ mix ecto.setup
  #
  # See the documentation for `Mix` for more info on aliases.
  defp aliases do
    [
      "ecto.setup": ["ecto.create", "ecto.migrate", "run priv/repo/seeds.exs"],
      "ecto.reset": ["ecto.drop", "ecto.setup"],
      test: ["ecto.create --quiet", "ecto.migrate", "test"]
    ]
  end
end
