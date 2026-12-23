defmodule Rbac.MixProject do
  use Mix.Project

  def project do
    [
      app: :rbac,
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
      {:tackle, github: "renderedtext/ex-tackle", tag: "v0.4.1"},
      # ex-tackle still asks for amqp 3.x
      {:amqp, "~> 4.1.1", override: true},
      {:amqp_client, "~> 4.2.1"},
      {:cowboy, "~> 2.21.0"},
      {:cowlib, "~> 2.22.0"}
    ]
  end

  defp elixirc_paths(:prod), do: ["lib"]
  defp elixirc_paths(_), do: ["lib", "test/support"]
end
