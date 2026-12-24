formatters = [ExUnit.CLIFormatter]

formatters =
  System.get_env("CI", "")
  |> case do
    "" ->
      formatters

    _ ->
      [JUnitFormatter | formatters]
  end

{:ok, _} = FunRegistry.start()

{:ok, _, _} = GRPC.Server.start([Support.FakeServices.RbacService], 50_052)

ExUnit.configure(formatters: formatters)
ExUnit.start(trace: true, capture_log: true)
