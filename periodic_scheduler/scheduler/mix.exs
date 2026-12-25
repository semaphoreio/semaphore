defmodule Scheduler.Mixfile do
  use Mix.Project

  def project do
    [
      app: :scheduler,
      version: "0.3.0",
      elixir: "~> 1.18",
      build_embedded: Mix.env() == :prod,
      start_permanent: Mix.env() == :prod,
      test_ignore_filters: [&String.starts_with?(&1, "test/fixtures/")],
      elixirc_paths: elixirc_paths(Mix.env()),
      deps: deps(),
      aliases: aliases()
    ]
  end

  # Configuration for the OTP application
  #
  # Type "mix help compile.app" for more information
  def application do
    # Specify extra applications you'll use from Erlang/Elixir
    [
      extra_applications: [:logger, :runtime_tools],
      env: [mix_env: Mix.env()],
      mod: {Scheduler.Application, []}
    ]
  end

  # Dependencies can be Hex packages:
  #
  #   {:my_dep, "~> 0.3.0"}
  #
  # Or git/path repositories:
  #
  #   {:my_dep, git: "https://github.com/elixir-lang/my_dep.git", tag: "0.1.0"}
  #
  # Type "mix help deps" for more examples and options
  defp deps do
    [
      # regular dependencies
      {:postgrex, "~> 0.23.1"},
      {:ecto, "~> 3.14.3"},
      {:ecto_sql, "~> 3.14.0"},
      {:scrivener_ecto, "~> 2.7"},
      {:paginator, "~> 1.2.0"},
      # paginator asks for plug_crypto 1, but works with 2
      {:plug_crypto, "~> 2.2.1", override: true},
      {:uuid, "~> 1.1"},
      {:jason, "~> 1.4.5"},
      {:grpc, "~> 1.1.0"},
      {:grpc_server, "~> 1.1.0"},
      {:mint, "~> 1.9"},
      {:protobuf, "~> 0.17.1"},
      {:cowboy, "~> 2.21.0"},
      {:cowlib, "~> 2.22.0"},
      {:quantum, "~> 3.5.0"},
      {:timex, "~> 3.7.13"},
      {:tzdata, "~> 1.2"},
      {:vmstats, "~> 2.4"},
      {:cachex, "~> 3.6.0"},
      # ex-tackle still asks for amqp 3
      {:amqp, "~> 4.1.1", override: true},
      {:amqp_client, "~> 4.2.1"},
      # internal dependencies
      {:definition_validator, path: "../definition_validator"},
      # renderedtext dependencies
      {:util, github: "renderedtext/elixir-util"},
      {:watchman, github: "renderedtext/ex-watchman", ref: "9a13fb1", override: true},
      {:log_tee, github: "renderedtext/log-tee"},
      {:tackle, github: "renderedtext/ex-tackle", tag: "v0.4.1"},
      {:feature_provider, path: "../../feature_provider"},
      # development dependencies
      {:ex_doc, "~> 0.19", only: :dev, runtime: false},
      {:credo, "~> 1.7.19", only: [:dev, :test], runtime: false},
      {:junit_formatter, "~> 3.4", only: [:test]}
    ]
  end

  defp aliases() do
    [
      "deps.local": ["local.hex --force", "local.rebar --force"],
      "deps.setup": ["deps.local", "deps.get"],
      "ecto.reset": ["ecto.drop", "ecto.setup"],
      "ecto.setup": ["ecto.create", "ecto.migrate"],
      setup: ["deps.setup", "ecto.setup"]
    ]
  end

  defp elixirc_paths(:test), do: ["lib", "test/support"]
  defp elixirc_paths(_), do: ["lib"]
end
