defmodule Secrethub.Grpc.AdapterTest do
  use ExUnit.Case

  alias GRPC.Client.Adapters.Mint.StreamResponseProcess
  alias Secrethub.Grpc.Adapter

  defmodule Answer do
    use GenServer

    def init(test), do: {:ok, test}

    def handle_call({:consume_response, what}, _from, test) do
      send(test, {:answer, what})
      {:reply, :ok, test}
    end
  end

  setup do
    start = {GenServer, :start_link, [Answer, self()]}
    answer = start_supervised!(%{id: :answer, start: start, restart: :temporary})
    collector = start_supervised!({Adapter, answer}, restart: :temporary)

    {:ok, answer: answer, collector: collector}
  end

  test "the frames of an answer are handed over as one", %{collector: collector} do
    ended = Process.monitor(collector)

    assert :ok = StreamResponseProcess.consume(collector, :headers, [])
    for frame <- ["a", "b", "c"], do: :ok = StreamResponseProcess.consume(collector, :data, frame)
    assert :ok = StreamResponseProcess.consume(collector, :trailers, [{"grpc-status", "0"}])
    assert :ok = StreamResponseProcess.done(collector)

    assert_receive {:DOWN, ^ended, :process, _pid, :normal}

    trailers = [{"grpc-status", "0"}]
    assert received() == [{:headers, []}, {:data, "abc"}, {:trailers, trailers}, :done]
  end

  test "an answer without trailers is handed over at its end", %{collector: collector} do
    assert :ok = StreamResponseProcess.consume(collector, :data, "a")
    assert :ok = StreamResponseProcess.done(collector)
    assert received() == [{:data, "a"}, :done]
  end

  test "an error goes on at once and ends the answer", %{collector: collector} do
    assert :ok = StreamResponseProcess.consume(collector, :data, "a")
    assert :ok = StreamResponseProcess.consume(collector, :error, :closed)
    assert received() == [{:error, :closed}, :done]
  end

  test "what follows an error is dropped", %{answer: answer, collector: collector} do
    assert :ok = StreamResponseProcess.consume(collector, :error, :closed)
    GenServer.stop(answer)

    assert :ok = StreamResponseProcess.consume(collector, :data, "a")
    assert :ok = StreamResponseProcess.consume(collector, :trailers, [])
    assert :ok = StreamResponseProcess.consume(collector, :error, :closed)
    assert :ok = StreamResponseProcess.done(collector)
    assert received() == [{:error, :closed}, :done]
  end

  test "the connection learns that nobody waits for the answer", %{collector: collector} do
    stop_supervised!(:answer)
    assert {:error, _reason} = StreamResponseProcess.consume(collector, :headers, [])
  end

  defp received do
    receive do
      {:answer, what} -> [what | received()]
    after
      0 -> []
    end
  end
end
