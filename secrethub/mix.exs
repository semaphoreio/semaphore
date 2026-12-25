defmodule Secrethub.Mixfile do
  use Mix.Project

  def project do
    [
      app: :secrethub,
      version: "0.1.0",
      elixir: "~> 1.20",
      elixirc_paths: elixirc_paths(Mix.env()),
      start_permanent: Mix.env() == :prod,
      aliases: aliases(),
      deps: deps()
    ]
  end

  # Run "mix help compile.app" to learn about applications.
  def application do
    [
      extra_applications: [:logger],
      mod: {Secrethub.Application, []}
    ]
  end

  # Specifies which paths to compile per environment.
  defp elixirc_paths(:test), do: ["lib", "test/support"]
  defp elixirc_paths(:dev), do: ["lib", "test/support"]
  defp elixirc_paths(_), do: ["lib"]

  # Run "mix help deps" to learn about dependencies.
  defp deps do
    [
      {:plug, "~> 1.21.0"},
      {:plug_cowboy, "~> 2.8.1"},
      {:grpc, "~> 1.1.0"},
      {:grpc_server, "~> 1.1.0"},
      {:mint, "~> 1.12"},
      {:protobuf, "~> 0.17.1"},
      {:cowboy, "~> 2.21.0"},
      {:cowlib, "~> 2.22.0"},
      {:watchman, github: "renderedtext/ex-watchman", ref: "9a13fb1"},
      {:cachex, "~> 3.6.0"},
      {:poison, "~> 5.0"},
      {:httpoison, "~> 1.8", only: [:dev, :test]},
      {:ex_crypto, github: "ntrepid8/ex_crypto", ref: "0997a1a"},
      {:ecto, "~> 3.14.3"},
      {:ecto_sql, "~> 3.14.0"},
      {:postgrex, "~> 0.23.1"},
      # poison asks for decimal 2, but works with 3
      {:decimal, "~> 3.2", override: true},
      {:fun_registry, github: "renderedtext/fun-registry", ref: "1a00bee", only: [:dev, :test]},
      {:paginator, "~> 1.2.0"},
      # paginator asks for plug_crypto 1, but works with 2
      {:plug_crypto, "~> 2.2.1", override: true},
      {:sentry, "~> 8.0.6"},
      {:logger_backends, "~> 1.0"},
      {:hackney, "1.23.0"},
      {:sentry_grpc, github: "renderedtext/sentry_grpc", ref: "83181aa"},
      {:jason, "~> 1.4"},
      {:joken, "~> 2.6.2"},
      {:jose, "~> 1.11.13"},
      {:junit_formatter, "~> 3.4", only: [:test]},
      #### Audit Logs
      # ex-tackle still asks for amqp 3
      {:amqp, "~> 4.1.1", override: true},
      {:amqp_client, "~> 4.2.1"},
      {:tackle, github: "renderedtext/ex-tackle", tag: "v0.4.1"},
      ### linting
      {:credo, "~> 1.7.19", only: [:dev, :test], runtime: false},
      {:mock, "~> 0.3.9", only: :test},
      {:feature_provider, path: "../feature_provider"},
      {:env_var_policy, path: "../env_var_policy"}
    ]
  end

  defp aliases do
    [
      sentry_recompile: ["compile", "deps.compile sentry --force"]
    ]
  end
end
