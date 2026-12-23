defmodule Dashboardhub.MixProject do
  use Mix.Project

  def project do
    [
      app: :dashboardhub,
      version: "0.1.0",
      elixir: "~> 1.20",
      elixirc_paths: elixirc_paths(Mix.env()),
      start_permanent: Mix.env() == :prod,
      deps: deps(),
      releases: releases()
    ]
  end

  # Run "mix help compile.app" to learn about applications.
  def application do
    [
      extra_applications: [:logger],
      mod: {Dashboardhub.Application, []}
    ]
  end

  defp releases do
    [
      dashboardhub: [
        include_executables_for: [:unix],
        applications: [
          runtime_tools: :permanent,
          dashboardhub: :permanent
        ]
      ]
    ]
  end

  # Specifies which paths to compile per environment.
  defp elixirc_paths(:test), do: ["lib", "test/support"]
  defp elixirc_paths(:dev), do: ["lib", "test/support"]
  defp elixirc_paths(_), do: ["lib"]

  # Run "mix help deps" to learn about dependencies.
  defp deps do
    [
      {:grpc, "~> 1.1"},
      {:grpc_server, "~> 1.1"},
      {:cowboy, "~> 2.21.0"},
      {:cowlib, "~> 2.22.0"},
      {:gun, "~> 2.7.0", only: :test},
      {:protobuf, "~> 0.17.1"},
      {:fun_registry, github: "renderedtext/fun-registry", only: [:dev, :test]},
      {:ecto, "~> 3.14.3"},
      {:ecto_sql, "~> 3.14.0"},
      {:postgrex, "~> 0.23.1"},
      {:poison, "~> 3.1"},
      {:watchman, github: "renderedtext/ex-watchman", ref: "9a13fb1"},
      {:tackle, github: "renderedtext/ex-tackle", tag: "v0.4.1"},
      # ex-tackle still asks for amqp 3
      {:amqp, "~> 4.1.1", override: true},
      {:amqp_client, "~> 4.2.1"},
      {:paginator, "~> 1.0"},
      # paginator still asks for plug_crypto 1.2
      {:plug_crypto, "~> 2.2", override: true},
      {:junit_formatter, "~> 3.1", only: [:test]},
      {:jason, "~> 1.2"},
      {:credo, "~> 1.7.19", only: [:dev, :test], runtime: false},
      {:sentry, "~> 8.0"},
      {:logger_backends, "~> 1.0"},
      {:hackney, "~> 1.23.0"}
    ]
  end
end
