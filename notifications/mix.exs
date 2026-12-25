defmodule Notifications.Mixfile do
  use Mix.Project

  def project do
    [
      app: :notifications,
      version: "0.1.0",
      elixir: "~> 1.18",
      elixirc_paths: elixirc_paths(Mix.env()),
      start_permanent: Mix.env() == :prod,
      deps: deps(),
      aliases: aliases()
    ]
  end

  def application do
    [
      mod: {Notifications.Application, []},
      extra_applications: [:logger, :runtime_tools, :sentry]
    ]
  end

  defp elixirc_paths(:test), do: ["lib", "test/support"]
  defp elixirc_paths(:dev), do: ["lib", "test/support"]
  defp elixirc_paths(_), do: ["lib"]

  defp deps do
    [
      # grpc_mock asks for grpc 0.x, but works with 1.1
      {:grpc, "~> 1.1.0", override: true},
      {:grpc_server, "~> 1.1.0"},
      {:gun, "~> 2.7.0"},
      {:protobuf, "~> 0.17.1"},
      {:cowboy, "~> 2.21.0"},
      {:cowlib, "~> 2.22.0"},
      # ex-tackle still asks for amqp 3
      {:amqp, "~> 4.1.1", override: true},
      {:amqp_client, "~> 4.2.1"},
      {:tackle, github: "renderedtext/ex-tackle", tag: "v0.4.1"},
      {:watchman, github: "renderedtext/ex-watchman", ref: "9a13fb1", override: true},
      {:poison, "~> 5.0.0"},
      # poison asks for decimal 2, but works with 3
      {:decimal, "~> 3.2", override: true},
      {:httpoison, "~> 1.8.2"},
      # Newer versions of hackney 1 give a whole answer the time that a part of it had before
      {:hackney, "1.18.1"},
      {:parse_trans, "~> 3.4.1", override: true},
      # The last one with the certificates that many servers of users still have
      {:certifi, "~> 2.14.0", override: true},
      {:ecto, "~> 3.14.3"},
      {:ecto_sql, "~> 3.14.0"},
      {:postgrex, "~> 0.23.1"},
      {:paginator, "~> 1.2.0"},
      # paginator asks for plug_crypto 1, but works with 2
      {:plug_crypto, "~> 2.2.1", override: true},
      {:util,
       github: "renderedtext/elixir-util", ref: "d45b317c405e38229187e07e19532e726bd7c095"},
      {:sentry, "~> 8.0.6"},
      {:logger_backends, "~> 1.0"},
      {:sentry_grpc, github: "renderedtext/sentry_grpc", ref: "83181aa"},
      {:jason, "~> 1.4.5"},
      {:grpc_mock, github: "renderedtext/grpc-mock", ref: "f91407c", only: [:dev, :test]},
      {:mock, "~> 0.3.9", only: [:dev, :test]},
      {:junit_formatter, "~> 3.4", only: [:test]},
      {:credo, "~> 1.7.19", only: [:dev, :test], runtime: false}
    ]
  end

  defp aliases do
    [
      sentry_recompile: ["compile", "deps.compile sentry --force"]
    ]
  end
end
