defmodule Badges.MixProject do
  use Mix.Project

  def project do
    [
      app: :badges,
      version: "0.0.1",
      elixir: "~> 1.20",
      elixirc_paths: elixirc_paths(Mix.env()),
      start_permanent: Mix.env() == :prod,
      deps: deps()
    ]
  end

  # Run "mix help compile.app" to learn about applications.
  def application do
    [
      extra_applications: [:logger],
      mod: {Badges.Application, []}
    ]
  end

  defp elixirc_paths(:test), do: ["lib", "test/support"]
  defp elixirc_paths(:dev), do: ["lib", "test/support"]
  defp elixirc_paths(_), do: ["lib"]

  # Run "mix help deps" to learn about dependencies.
  defp deps do
    [
      {:plug, "~> 1.21"},
      {:plug_cowboy, "~> 2.8"},
      # Both cowboy 2.21 and gun 2.7 work with cowlib 2.22, and grpc 1.1 needs gun 2.7.
      {:cowlib, "~> 2.22.0"},
      {:gun, "~> 2.7.0"},
      # grpc_mock asks for grpc 0.x, but works with 1.1.
      {:grpc, "~> 1.1.0", override: true},
      {:grpc_server, "~> 1.1.0", only: [:dev, :test]},
      {:protobuf, "~> 0.17.1"},
      {:grpc_mock,
       github: "renderedtext/grpc-mock",
       ref: "f91407c9e215212166a4e0e12340017ff3c82f3c",
       only: [:dev, :test]},
      {:watchman,
       github: "renderedtext/ex-watchman", ref: "9a13fb1992967857570e09130c55efb3e4ef577f"},
      {:cachex, "~> 3.6"},
      {:sentry, "~> 7.2.5"},
      # 1.24 and 1.25 have an open advisory that 1.23 does not have.
      {:hackney, "~> 1.23.0"},
      {:logger_backends, "~> 1.0"},
      {:jason, "~> 1.4"},
      {:mix_audit, "~> 2.1", only: [:dev, :test], runtime: false},
      {:sobelow, "~> 0.13", only: :dev},
      {:junit_formatter, "~> 3.1", only: [:test]},
      {:credo, "~> 1.7", only: [:dev, :test], runtime: false}
    ]
  end
end
