defmodule Front.Mixfile do
  use Mix.Project

  def project do
    [
      app: :front,
      version: "0.0.1",
      elixir: "~> 1.12",
      elixirc_paths: elixirc_paths(Mix.env()),
      compilers: [:phoenix] ++ Mix.compilers(),
      start_permanent: Mix.env() == :prod,
      deps: deps(),
      test_coverage: [tool: ExCoveralls],
      elixirc_options: [no_warn_undefined: [IEx.Pry, IEx]],
      aliases: aliases(),
      releases: releases()
    ]
  end

  def application do
    [
      mod: {Front.Application, []},
      extra_applications: [:logger, :runtime_tools, :sentry]
    ]
  end

  # Specifies which paths to compile per environment.
  defp elixirc_paths(:test), do: ["lib", "test/support"]
  defp elixirc_paths(:dev), do: ["lib", "test/support"]
  defp elixirc_paths(_), do: ["lib"]

  defp deps do
    [
      {:plug, "~> 1.21"},
      # phoenix 1.6 asks for plug_crypto 1.2, but works with 2.2
      {:plug_crypto, "~> 2.2", override: true},
      {:plug_cowboy, "~> 2.8.1"},
      {:etag_plug, "~> 1.0"},
      {:phoenix, "~> 1.6.19", override: true},
      {:phoenix_html, "~> 3.0.0", override: true},
      {:phoenix_ecto, "~> 4.0"},
      {:phoenix_live_reload, "~> 1.3", only: :dev},
      {:poison, "~> 6.0", override: true},
      {:gettext, "~> 0.24.0"},
      # grpc_mock asks for grpc 0.x, but works with 1.1
      {:grpc, "~> 1.1.0", override: true},
      {:grpc_server, "~> 1.1.0", only: [:dev, :test]},
      {:mint, "~> 1.12"},
      {:protobuf, "~> 0.17.1"},
      {:googleapis, "~> 0.1.0"},
      {:cowboy, "~> 2.21.0"},
      {:cowlib, "~> 2.22.0"},
      {:decimal, "~> 3.0", override: true},
      {:watchman, github: "renderedtext/ex-watchman", ref: "1ff788c", override: true},
      {:traceman, github: "renderedtext/traceman"},
      {:cacheman, github: "renderedtext/ex-cacheman"},
      {:timex, "~> 3.7.12"},
      {:sentry, "~> 8.1"},
      {:logger_backends, "~> 1.0"},
      {:jason, "~> 1.1"},
      {:cachex, "~> 3.6"},
      {:httpoison, "~> 1.8.2"},
      {:uuid, "~> 1.1"},
      {:wallaby, "~> 0.30", runtime: false, only: [:dev, :test]},
      {:fun_registry, github: "renderedtext/fun-registry", only: [:dev, :test]},
      {:grpc_mock, github: "renderedtext/grpc-mock", ref: "f91407c", only: [:dev, :test]},
      {:yaml_elixir, "~> 2.13"},
      {:junit_formatter, "~> 3.4", only: [:test]},
      {:mock, "~> 0.3.8", only: :test},
      {:mox, "~> 1.0", only: :test},
      {:util, github: "renderedtext/elixir-util"},
      {:typed_struct, "~> 0.1.4"},
      # ex-tackle still asks for amqp 3
      {:amqp, "~> 4.1.1", override: true},
      {:amqp_client, "~> 4.2.1"},
      {:tackle, github: "renderedtext/ex-tackle", tag: "v0.4.1"},
      {:jsx, "~> 2.9", override: true},
      {:csv, "~> 2.3"},
      {:crontab, "~> 1.1.10"},
      {:mix_audit, "~> 2.1", only: [:dev, :test], runtime: false},
      {:sobelow, "~> 0.14", only: :dev},
      {:plug_content_security_policy, "~> 0.2.1"},
      {:faker, "~> 0.19", only: [:dev, :test]},
      {:joken, "~> 2.4"},
      {:excoveralls, "~> 0.18", only: :test},
      {:stream_data, "~> 1.4", only: [:dev, :test]},
      {:credo, "~> 1.7", only: [:dev, :test], runtime: false},
      {:feature_provider, path: "../feature_provider"},
      # since ex_crypto's maintainer didn't release the version for OTP 24, we're using the git ref
      {:ex_crypto, github: "ntrepid8/ex_crypto", ref: "0997a1aaebe701523c0a9b71d4acec4a1819354e"},
      {:money, "~> 1.12.4"},
      {:quantum, "~> 3.0"}
    ]
  end

  defp aliases do
    [
      sentry_recompile: ["compile", "deps.compile sentry --force"],
      "assets.deploy": ["cmd --cd assets env MIX_ENV=prod node build.js", "phx.digest"]
    ]
  end

  defp releases do
    [
      front: [
        include_executables_for: [:unix]
      ]
    ]
  end
end
