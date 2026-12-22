defmodule Projecthub.Mixfile do
  use Mix.Project

  def project do
    [
      app: :projecthub,
      version: "0.1.0",
      elixir: "~> 1.20",
      elixirc_paths: elixirc_paths(Mix.env()),
      start_permanent: Mix.env() == :prod,
      deps: deps()
    ]
  end

  # Run "mix help compile.app" to learn about applications.
  def application do
    [
      extra_applications: [:logger, :sentry],
      mod: {Projecthub.Application, []}
    ]
  end

  # Specifies which paths to compile per environment.
  defp elixirc_paths(:test), do: ["lib", "test/support"]
  defp elixirc_paths(:dev), do: ["lib", "test/support"]
  defp elixirc_paths(_), do: ["lib"]

  # Run "mix help deps" to learn about dependencies.
  defp deps do
    [
      {:plug, "~> 1.21"},
      {:plug_cowboy, "~> 2.8.1"},
      {:grpc, "~> 1.1"},
      {:grpc_server, "~> 1.1", only: [:dev, :test]},
      {:gun, "~> 2.7.0"},
      {:protobuf, "~> 0.17.1"},
      # cowlib 2.23 needs gun 2.8, and grpc 1.1 allows only gun 2.7
      {:cowboy, "~> 2.21.0"},
      {:cowlib, "~> 2.22.0"},
      {:watchman, github: "renderedtext/ex-watchman", ref: "9a13fb1"},
      {:timex, "~> 3.1"},
      {:cachex, "~> 3.6"},
      {:poison, "~> 3.1"},
      {:httpoison, "~> 1.8", only: [:dev, :test]},
      {:fun_registry, github: "renderedtext/fun-registry", only: [:dev, :test]},
      {:sentry, "~> 7.2"},
      {:logger_backends, "~> 1.0"},
      # sentry deps
      # hackney 1.24 and 1.25 have an open advisory that 1.23 does not have
      {:hackney, "~> 1.23.0"},
      {:jason, "~> 1.1"},
      {:junit_formatter, "~> 3.4", only: [:test]},
      {:credo, "~> 1.7.19", only: [:dev, :test], runtime: false},
      {:uuid, github: "okeuday/uuid", only: [:dev, :test]}
    ]
  end
end
