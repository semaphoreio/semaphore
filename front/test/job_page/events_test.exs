defmodule JobPage.EventsTest do
  use FrontWeb.ConnCase

  describe "fetch_events" do
    test "returns whole job log in test" do
      {:ok, events} = JobPage.Events.fetch_events("019583d5-0f5d-485a-88e3-82bc7f97df3c", 0)

      assert events.next == "null"
      assert is_list(events.events)
    end
  end

  describe "raw_logs" do
    test "returns whole job log in test" do
      log = JobPage.Events.raw_logs("43dfb721-42e3-48d5-871a-d0c2231435d9", 0, 1000)

      assert log =~
               "\e[31mDECODING LOG FAILED[at position: 79]: {\"event\":\"cmd_output\",\"timestamp\":1720124473,\"output\":\"/home/semaphore/.toolb{\"event\":\"cmd_output\",\"timestamp\":1720124528,\"output\":\"  \\u001b[36mINFO\\u001b[0m[4191] Collected diags bundle:\\r\\n  ==== Begin collecting diagnostics. ====\\r\\n  Collec\"}\e[0m"
    end
  end

  describe "a log with all kinds of events and one that is cut off" do
    @log_id "5b7e2f90-1c3d-4e8a-9f60-2a4c6e8b0d1f"
    @cut_off ~s(\e[31mDECODING LOG FAILED[at position: 29]: {"event":"cmd_output","timest\e[0m\r\n)

    test "as text has the commands and their output" do
      assert JobPage.Events.raw_logs(@log_id, 0, 0) == "make\none\n#{@cut_off}two\n"
      assert JobPage.Events.raw_logs(@log_id, 0, 3) == "make\none\n"
    end

    test "as JSON has every event, in order" do
      assert {:ok, %{events: events, next: 7}} = JobPage.Events.fetch_events(@log_id, 0)

      assert [
               %{"event" => "job_started", "timestamp" => 1},
               %{"event" => "cmd_started", "timestamp" => 2, "directive" => "make"},
               %{"event" => "cmd_output", "timestamp" => 3, "output" => "one\n"},
               %{"event" => "cmd_output", "timestamp" => 3, "output" => @cut_off},
               %{"event" => "cmd_output", "timestamp" => 5, "output" => "two\n"},
               %{"event" => "cmd_finished", "timestamp" => 6, "exit_code" => 0},
               %{"event" => "job_finished", "timestamp" => 7, "result" => "passed"}
             ] = Enum.map(events, &Jason.decode!/1)

      assert JobPage.Events.raw_events(@log_id, 0, 0) ==
               ~s({ "events": [#{Enum.join(events, ",")}] })
    end
  end
end
