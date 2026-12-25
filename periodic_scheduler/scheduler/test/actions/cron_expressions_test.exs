defmodule Scheduler.Actions.CronExpressionsTest do
  @moduledoc "The dates of a saved cron expression have to stay the same, always in UTC."

  use ExUnit.Case, async: false

  alias Crontab.CronExpression.Parser
  alias Crontab.Scheduler, as: Cron
  alias Scheduler.Actions.CronValidator
  alias Scheduler.Workers.QuantumScheduler

  # Around both changes of the summer time in Europe and in the USA, and the end of February
  @starts [
    ~N[2026-03-07 23:59:30],
    ~N[2026-03-28 23:59:30],
    ~N[2026-10-24 23:59:30],
    ~N[2026-10-31 23:59:30],
    ~N[2027-02-27 12:00:00],
    ~N[2028-02-27 12:00:00]
  ]

  @expressions "../fixtures/cron_expressions.exs"
               |> Path.expand(__DIR__)
               |> Code.eval_file()
               |> elem(0)

  test "there are accepted and refused expressions" do
    {refused, accepted} = Enum.split_with(@expressions, &match?({_, "" <> _}, &1))

    assert length(accepted) > 60
    assert length(refused) > 15
  end

  for {{expression, expected}, index} <- Enum.with_index(@expressions) do
    @tag expression: expression, expected: expected
    test "#{index}: #{inspect(expression)}", %{expression: expression, expected: expected} do
      assert dates(expression) == expected
    end
  end

  test "a job runs once a minute at most, in UTC, at its own second" do
    start_supervised!(QuantumScheduler)

    for at <- ["*/5 1,2,3 * * *", " 0 0 * * * ", "@daily"] do
      id = UUID.uuid4()
      {:ok, _job} = QuantumScheduler.start_periodic_job(%{id: id, at: at})
      job = QuantumScheduler.find_job(String.to_atom(id))
      {:ok, schedule} = Parser.parse(String.trim(at))

      assert %{timezone: :utc, overlap: true, state: :active} = job
      assert job.run_strategy == %Quantum.RunStrategy.Local{nodes: nil}
      assert {Scheduler.Actions, :start_schedule_task, [^id, %DateTime{}]} = job.task
      assert %{extended: true, second: [second]} = job.schedule
      assert second in 0..59
      assert %{job.schedule | extended: false, second: schedule.second} == schedule
    end
  end

  defp dates(expression) do
    case CronValidator.parse(expression) do
      {:ok, schedule} ->
        Enum.map(@starts, fn start ->
          schedule
          |> Cron.get_next_run_dates(start)
          |> Enum.take(4)
          |> Enum.map(&NaiveDateTime.to_string/1)
        end)

      {:error, {:error, message}} ->
        message
    end
  end
end
