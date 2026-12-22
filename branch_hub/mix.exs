defmodule BranchHub.MixProject do
  use Mix.Project

  def project do
    [
      app: :branch_hub,
      version: "0.1.0",
      elixir: "~> 1.12",
      elixirc_paths: elixirc_paths(Mix.env()),
      start_permanent: Mix.env() == :prod,
      deps: deps(),
      aliases: aliases()
    ]
  end

  def application do
    [
      mod: {BranchHub.Application, []},
      extra_applications: [:logger, :sentry]
    ]
  end

  defp elixirc_paths(:test), do: ["lib", "test/support"]
  defp elixirc_paths(_), do: ["lib"]

  defp deps do
    [
      {:ecto_sql, "~> 3.14"},
      {:scrivener_ecto, "~> 2.0"},
      {:postgrex, "~> 0.23.1"},
      {:protobuf, "~> 0.17.1"},
      {:grpc, "~> 1.1"},
      {:grpc_server, "~> 1.1"},
      {:gun, "~> 2.7"},
      # grpc 1.1 needs gun 2.7, which crashes on a result of cowlib 2.23 when data
      # arrives after a cancelled stream. Hold cowlib until grpc allows gun 2.8.
      {:cowlib, "~> 2.22.0"},
      {:junit_formatter, "~> 3.3", only: [:test]},
      {:log_tee, github: "renderedtext/log-tee"},
      {:util, github: "renderedtext/elixir-util"},
      {:watchman, github: "renderedtext/ex-watchman", ref: "9a13fb1", override: true},
      {:uuid, "~> 1.1"},
      {:sentry_grpc, github: "renderedtext/sentry_grpc", ref: "83181aa"},
      {:sentry, "~> 8.0"},
      {:logger_backends, "~> 1.0"},
      {:jason, "~> 1.1"},
      {:hackney, "~> 1.25"},
      {:credo, "~> 1.7.19", only: [:dev, :test]}
    ]
  end

  defp aliases do
    [sentry_recompile: ["compile", "deps.compile sentry --force"]]
  end
end
