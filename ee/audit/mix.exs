defmodule Audit.MixProject do
  use Mix.Project

  def project do
    [
      app: :audit,
      version: "0.1.0",
      elixir: "~> 1.20",
      elixirc_paths: elixirc_paths(Mix.env()),
      start_permanent: Mix.env() == :prod,
      deps: deps(),
      aliases: aliases(),
      releases: releases()
    ]
  end

  # Run "mix help compile.app" to learn about applications.
  def application do
    [
      extra_applications: [:logger, :sentry, :ssl],
      mod: {Audit.Application, []}
    ]
  end

  #
  # Specifies which paths to compile per environment.
  defp elixirc_paths(:test), do: ["lib", "test/support"]
  defp elixirc_paths(:dev), do: ["lib", "test/support"]
  defp elixirc_paths(_), do: ["lib"]

  # Run "mix help deps" to learn about dependencies.
  defp deps do
    [
      # grpc_mock asks for grpc 0.x, but works with 1.1
      {:grpc, "~> 1.1.0", override: true},
      {:grpc_server, "~> 1.1.0"},
      {:mint, "~> 1.9"},
      {:cowboy, "~> 2.21.0"},
      {:cowlib, "~> 2.22.0"},
      # ex-tackle still asks for amqp 3
      {:amqp, "~> 4.1.1", override: true},
      {:amqp_client, "~> 4.2.1"},
      {:grpc_mock, github: "renderedtext/grpc-mock", ref: "f91407c", only: [:dev, :test]},
      {:protobuf, "~> 0.17.1"},
      {:ecto, "~> 3.14.3"},
      {:ecto_sql, "~> 3.14.0"},
      {:postgrex, "~> 0.23.1"},
      {:tackle, github: "renderedtext/ex-tackle", tag: "v0.4.1"},
      {:poison, "~> 3.1"},
      # util asks for it without a version
      {:watchman, github: "renderedtext/ex-watchman", ref: "9a13fb1", override: true},
      {:jason, "~> 1.4"},
      {:sentry, "~> 8.0"},
      # ex_aws asks for hackney 4, but works with 1.25, which sentry needs
      {:hackney, "~> 1.25", override: true},
      {:sentry_grpc, github: "renderedtext/sentry_grpc", ref: "83181aa"},
      {:util, github: "renderedtext/elixir-util"},
      # used for feature flags
      {:uuid, "~> 1.1"},
      # used for feature flags
      {:yaml_elixir, "~> 2.13"},
      {:paginator, "~> 1.2"},
      # paginator asks for plug_crypto 1, but works with 2
      {:plug_crypto, "~> 2.2", override: true},
      # used for audit streaming
      {:ex_aws, "~> 2.8.3"},
      {:ex_aws_s3, "~> 2.6.1"},
      {:sweet_xml, "~> 0.6"},
      {:csv, "~> 2.3"},
      {:timex, "~> 3.0"},
      {:cachex, "~> 3.2"},
      {:feature_provider, path: "../../feature_provider"},
      {:inet_cidr, "~> 1.0.0"},
      {:credo, "~> 1.7.19", only: [:dev, :test], runtime: false},
      {:junit_formatter, "~> 3.1", only: [:test]}
    ]
  end

  defp aliases do
    [
      sentry_recompile: ["compile", "deps.compile sentry --force"]
    ]
  end

  defp releases do
    [
      audit: [
        include_executables_for: [:unix]
      ]
    ]
  end
end
