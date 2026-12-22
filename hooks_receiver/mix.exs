defmodule HooksReceiver.MixProject do
  use Mix.Project

  def project do
    [
      app: :hooks_receiver,
      version: "0.1.0",
      elixir: "~> 1.20",
      start_permanent: Mix.env() == :prod,
      deps: deps()
    ]
  end

  def application do
    [
      extra_applications: [:logger, :amqp],
      mod: {HooksReceiver.Application, []}
    ]
  end

  defp deps do
    [
      {:util, github: "renderedtext/elixir-util"},
      {:plug_cowboy, "~> 2.8"},
      # ex-tackle still asks for amqp 3.x
      {:amqp, "~> 4.1", override: true},
      {:amqp_client, "~> 4.2.1"},
      {:tackle, github: "renderedtext/ex-tackle", tag: "v0.4.1"},
      # grpc_mock still asks for grpc 0.x
      {:grpc, "~> 1.1", override: true},
      {:grpc_server, "~> 1.1", only: [:dev, :test]},
      {:gun, "~> 2.7.0"},
      {:protobuf, "~> 0.17.1"},
      {:grpc_mock, github: "renderedtext/grpc-mock", branch: "grpc08", only: [:dev, :test]},
      {:cachex, "~> 3.6"},
      {:httpoison, "~> 3.0", only: :test},
      {:credo, "~> 1.7", only: [:dev, :test], runtime: false},
      {:mock, "~> 0.3.0", only: :test},
      {:junit_formatter, "~> 3.1", only: [:test]}
    ]
  end
end
