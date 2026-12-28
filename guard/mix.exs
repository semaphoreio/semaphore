defmodule Guard.Mixfile do
  use Mix.Project

  def project do
    [
      app: :guard,
      version: "0.1.0",
      elixir: "~> 1.20",
      elixirc_paths: elixirc_paths(Mix.env()),
      # Only the fake services for development use them, and a release doesn't have them
      elixirc_options: [no_warn_undefined: [FunRegistry, Support.StubbedProvider]],
      start_permanent: Mix.env() == :prod,
      deps: deps(),
      aliases: aliases()
    ]
  end

  def application do
    [
      mod: {Guard.Application, []},
      extra_applications: [:logger, :sentry, :httpoison, :gen_retry, :ssl]
    ]
  end

  defp elixirc_paths(:prod), do: ["lib"]
  defp elixirc_paths(_), do: ["lib", "test/support"]

  defp deps do
    [
      {:grpc, "~> 1.1.0"},
      {:grpc_server, "~> 1.1.0"},
      {:mint, "~> 1.12"},
      {:protobuf, "~> 0.17.1"},
      {:cowboy, "~> 2.21.0"},
      {:cowlib, "~> 2.22.0"},
      {:plug, "~> 1.21.0"},
      {:plug_cowboy, "~> 2.8.1"},
      {:httpoison, "~> 1.8"},
      {:gen_retry, "~> 1.4.0"},
      {:mix_test_watch, "~> 1.4", only: :dev},
      {:fun_registry, github: "renderedtext/fun-registry", ref: "5e38666", only: [:dev, :test]},
      {:tentacat, "~> 2.0"},
      {:watchman, github: "renderedtext/ex-watchman", ref: "9a13fb1", override: true},
      {:postgrex, "~> 0.23.1"},
      {:ecto, "~> 3.14.3"},
      {:ecto_sql, "~> 3.14.0"},
      # ex_marshal still asks for decimal 2.x
      {:decimal, "~> 3.2", override: true},
      {:flop, "~> 0.26.1"},
      {:tackle, github: "renderedtext/ex-tackle", tag: "v0.4.1"},
      # ex-tackle still asks for amqp 3.x
      {:amqp, "~> 4.1.1", override: true},
      {:amqp_client, "~> 4.2.1"},
      {:mock, "~> 0.3.0", only: :test},
      {:sentry, "~> 8.0"},
      {:logger_backends, "~> 1.0"},
      {:jason, "~> 1.4"},
      {:exvcr, "~> 0.10", only: :test},
      {:jsx, "~> 3.1", override: true},
      {:cachex, "~> 3.3"},
      {:junit_formatter, "~> 3.1", only: [:test]},
      {:util, github: "renderedtext/elixir-util", ref: "34548a4"},
      {:plug_rails_cookie_session_store, "~> 2.0"},
      {:yaml_elixir, "~> 2.13.1"},
      {:mox, "~> 1.0", only: [:dev, :test]},
      {:feature_provider, path: "../feature_provider"},
      {:ex_marshal,
       github: "renderedtext/ex_marshal", ref: "b729808efefb6c61e53b6de13c79c28e2594e97a"},
      {:unplug, "~> 1.0.0"},
      {:credo, "~> 1.7.19", only: [:dev, :test], runtime: false},
      {:openid_connect,
       github: "firezone/openid_connect", ref: "dee689382699fce7a6ca70084ccbc8bc351d3246"},
      # openid_connect doesn't know the form in which newer versions return a failed request
      {:finch, "~> 0.19.0"},
      {:remote_ip, "~> 1.1"},
      {:ueberauth_github, "~> 0.8"},
      {:oauth2, "~> 2.1"},
      {:ueberauth_gitlab_strategy, "~> 0.4"},
      {:tesla, "~> 1.23.0"},
      {:castore, "~> 1.0"},
      {:joken, "~> 2.6.2"},
      {:jose, "~> 1.11.13"},
      {:hackney, "~> 1.20"},
      {:argon2_elixir, "~> 4.0"},
      {:quantum, "~> 3.0"}
    ]
  end

  defp aliases do
    [sentry_recompile: ["compile", "deps.compile sentry --force"]]
  end
end
