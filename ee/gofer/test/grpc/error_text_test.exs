defmodule Gofer.Grpc.ErrorTextTest do
  @moduledoc "The text of an error, as it is sent."
  use ExUnit.Case

  alias Gofer.Grpc.ErrorText
  alias InternalApi.Gofer.DeploymentTargets.DescribeRequest

  @describe "/InternalApi.Gofer.DeploymentTargets.DeploymentTargets/Describe"
  @version "/InternalApi.Gofer.Switch/Version"

  setup do
    {:ok, _deleted} =
      Ecto.Adapters.SQL.query(Gofer.EctoRepo, "truncate table deployments cascade;")

    :ok
  end

  test "printable text is sent as it is" do
    assert ErrorText.encode("page 1: \"a/b\" isn't {valid}~") == "page 1: \"a/b\" isn't {valid}~"
  end

  test "a percent sign and other characters are encoded" do
    assert ErrorText.encode("50% é\n") == "50%25 %C3%A9%0A"
    assert "50% é\n" |> ErrorText.encode() |> URI.decode() == "50% é\n"
  end

  test "a refused call" do
    request = DescribeRequest.encode(%DescribeRequest{target_id: Ecto.UUID.generate()})

    assert %{"grpc-status" => "5", "grpc-message" => "Not found"} = headers(@describe, request)
  end

  test "a call that raises" do
    request = DescribeRequest.encode(%DescribeRequest{target_id: "not an id"})

    ExUnit.CaptureLog.capture_log(fn ->
      assert %{"grpc-status" => "2", "grpc-message" => "Internal Server Error"} =
               headers(@describe, request)
    end)
  end

  test "a call that is answered has no text" do
    assert %{"grpc-status" => "0", "grpc-message" => ""} = headers(@version, "")
  end

  # The client library decodes the text, so the connection is used directly.
  defp headers(path, request) do
    {:ok, conn} =
      Mint.HTTP.connect(:http, "localhost", 50_055, protocols: [:http2], mode: :passive)

    message = <<0, byte_size(request)::32, request::binary>>
    headers = [{"content-type", "application/grpc"}, {"te", "trailers"}]
    {:ok, conn, ref} = Mint.HTTP.request(conn, "POST", path, headers, message)

    received = receive_headers(conn, ref, [])
    Mint.HTTP.close(conn)
    Map.new(received)
  end

  defp receive_headers(conn, ref, headers) do
    {:ok, conn, responses} = Mint.HTTP.recv(conn, 0, 5_000)

    headers =
      headers ++ for {:headers, ^ref, received} <- responses, header <- received, do: header

    if {:done, ref} in responses, do: headers, else: receive_headers(conn, ref, headers)
  end
end
