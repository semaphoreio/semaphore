defmodule Projecthub.MixProject do
  use Mix.Project

  def project do
    [
      app: :projecthub,
      version: "0.1.0",
      elixir: "~> 1.18",
      elixirc_paths: elixirc_paths(Mix.env()),
      start_permanent: Mix.env() == :prod,
      deps: deps(),
      aliases: aliases(),
      releases: releases()
    ]
  end

  def application do
    [
      mod: {Projecthub.Application, []},
      extra_applications: [:logger, :tackle, :sentry]
    ]
  end

  defp elixirc_paths(:test), do: ["lib", "test/support"]
  defp elixirc_paths(:dev), do: ["lib", "test/support"]
  defp elixirc_paths(_), do: ["lib"]

  defp deps do
    [
      {:ecto, "~> 3.14.3"},
      {:ecto_sql, "~> 3.14.0"},
      {:scrivener_ecto, "~> 2.7.0"},
      {:paginator, "~> 1.2.0"},
      # paginator asks for plug_crypto 1, but works with 2
      {:plug_crypto, "~> 2.2.1", override: true},
      {:postgrex, "~> 0.23.1"},
      {:grpc, "~> 1.1.0"},
      {:grpc_server, "~> 1.1.0"},
      {:mint, "~> 1.12"},
      {:protobuf, "~> 0.17.1"},
      {:cowboy, "~> 2.21.0"},
      {:cowlib, "~> 2.22.0"},
      {:tackle, github: "renderedtext/ex-tackle", tag: "v0.4.1"},
      # ex-tackle still asks for amqp 3
      {:amqp, "~> 4.1.1", override: true},
      {:amqp_client, "~> 4.2.1"},
      {:jsx, "~> 3.1", override: true},
      {:timex, "~> 3.7.13"},
      {:tentacat, "~> 2.0"},
      {:decimal, "~> 3.2", override: true},
      # Version 1.25 has a critical advisory that this one does not have
      {:hackney, "~> 1.23.0", override: true},
      {:watchman, github: "renderedtext/ex-watchman", ref: "9a13fb1"},
      {:sentry, "~> 8.0.6"},
      {:logger_backends, "~> 1.0"},
      {:sentry_grpc, github: "renderedtext/sentry_grpc", ref: "83181aa"},
      {:jason, "~> 1.4.5"},
      {:mock, "~> 0.3.9", only: :test},
      {:fun_registry, github: "renderedtext/fun-registry", only: [:dev, :test]},
      {:exvcr, "~> 0.10", only: :test},
      {:junit_formatter, "~> 3.4", only: [:test]},
      {:credo, "~> 1.7.19", only: [:dev, :test], runtime: false},
      {:mix_test_watch, "~> 1.4", only: [:dev, :test], runtime: false},
      {:feature_provider, path: "../feature_provider"},
      {:yaml_elixir, ">= 2.0.0"},
      {:ymlr, "~> 5.0"},
      {:cachex, "~> 4.0.3"},
      {:quantum, "~> 3.5.3"}
    ]
  end

  defp aliases do
    [sentry_recompile: ["compile", "deps.compile sentry --force"]]
  end

  defp releases do
    [
      projecthub: [
        include_executables_for: [:unix]
      ]
    ]
  end
end
