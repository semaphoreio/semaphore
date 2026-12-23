defmodule HooksProcessor.MixProject do
  use Mix.Project

  def project do
    [
      app: :hooks_processor,
      version: "0.1.0",
      elixir: "~> 1.20",
      elixirc_paths: elixirc_paths(Mix.env()),
      start_permanent: Mix.env() == :prod,
      deps: deps()
    ]
  end

  defp elixirc_paths(:test), do: ["lib", "test/support"]
  defp elixirc_paths(_), do: ["lib"]

  def application do
    [
      extra_applications: [:logger, :tackle],
      mod: {HooksProcessor.Application, []}
    ]
  end

  defp deps do
    [
      {:plug_cowboy, "~> 2.8.1"},
      {:cowboy, "~> 2.21.0"},
      {:cowlib, "~> 2.22.0"},
      {:httpoison, "~> 2.0"},
      # sentry asks for hackney 1.x, and the releases after 1.23.0 have a critical advisory
      {:hackney, "~> 1.23.0"},
      {:credo, "~> 1.7", only: [:dev, :test], runtime: false},
      {:log_tee, github: "renderedtext/log-tee"},
      # ex-tackle still asks for amqp 3.x
      {:amqp, "~> 4.1.1", override: true},
      {:amqp_client, "~> 4.2.1"},
      {:tackle, github: "renderedtext/ex-tackle", tag: "v0.4.1"},
      {:util, github: "renderedtext/elixir-util"},
      {:watchman, github: "renderedtext/ex-watchman", tag: "v0.3.0", override: true},
      {:grpc_mock, github: "renderedtext/grpc-mock", branch: "grpc08", only: [:dev, :test]},
      # grpc_mock still asks for grpc 0.x
      {:grpc, "~> 1.1", override: true},
      {:grpc_server, "~> 1.1"},
      {:gun, "~> 2.7.0"},
      {:protobuf, "~> 0.17.1"},
      {:ecto, "~> 3.14.3"},
      {:ecto_sql, "~> 3.14.0"},
      {:postgrex, "~> 0.23.1"},
      {:uuid, "~> 1.1"},
      {:logger_json, "~> 7.0"},
      {:jason, "~> 1.4"},
      {:junit_formatter, "~> 3.1", only: [:test]},
      {:sentry, "~> 10.9.0"},
      {:sentry_grpc, github: "radwo/sentry_grpc", branch: "grpc08"}
    ]
  end
end
