defmodule Scouter.MixProject do
  @moduledoc false
  use Mix.Project

  def project do
    [
      app: :scouter,
      version: "0.1.0",
      elixir: "~> 1.20",
      elixirc_paths: elixirc_paths(Mix.env()),
      start_permanent: Mix.env() == :prod,
      deps: deps(),
      test_coverage: [tool: ExCoveralls],
      releases: releases(),
      aliases: aliases()
    ]
  end

  # Run "mix help compile.app" to learn about applications.
  def application do
    [
      extra_applications: [:logger],
      mod: {Scouter.Application, []}
    ]
  end

  defp releases do
    [
      scouter: [
        include_executables_for: [:unix],
        applications: [
          runtime_tools: :permanent,
          scouter: :permanent
        ]
      ]
    ]
  end

  defp aliases do
    [
      test: ["ecto.create --quiet", "ecto.migrate", "test"]
    ]
  end

  defp elixirc_paths(:test), do: ["lib", "test/support"]
  defp elixirc_paths(:dev), do: ["lib", "test/support"]
  defp elixirc_paths(_), do: ["lib"]

  # Run "mix help deps" to learn about dependencies.
  defp deps do
    [
      {:credo, "~> 1.7", only: [:dev, :test]},
      {:ecto, "~> 3.14"},
      {:ecto_sql, "~> 3.14"},
      {:postgrex, "~> 0.23.1"},
      {:watchman, github: "renderedtext/ex-watchman"},
      {:excoveralls, "~> 0.18", only: :test},
      {:grpc, "~> 1.1"},
      {:grpc_server, "~> 1.1"},
      {:gun, "~> 2.7", only: :test},
      {:protobuf, "~> 0.17.1"},
      {:junit_formatter, "~> 3.4", only: [:test]}
    ]
  end
end
