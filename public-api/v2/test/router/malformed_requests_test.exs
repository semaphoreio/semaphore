defmodule PublicAPI.Router.MalformedRequestsTest do
  @moduledoc """
  Requests that can't be read, and the limits for their size, over a plain socket.
  """
  use ExUnit.Case

  @org_id "92be62c2-9cf4-4dad-b168-d6efa6aa5e21"

  setup do
    Support.Stubs.reset()
    user_id = UUID.uuid4()
    Support.Stubs.PermissionPatrol.add_all_permissions(@org_id, user_id)
    {:ok, user_id: user_id}
  end

  describe "a body that can't be read" do
    test "text that isn't UTF-8, in a form and in the address", ctx do
      form = "application/x-www-form-urlencoded"
      assert {400, "Something went wrong"} = post(ctx, "/yaml", "a=%ff", form)
      assert {400, "Something went wrong"} = post(ctx, "/yaml?a=%ff", "{}")
    end

    test "a wrong percent sign is taken as it is", ctx do
      form = "application/x-www-form-urlencoded"
      assert {422, _} = post(ctx, "/yaml", "a=%zz", form)
      assert {422, _} = post(ctx, "/yaml?a=%zz", "{}")
    end
  end

  describe "the size of a body" do
    test "JSON up to 8 MB is read", ctx do
      for size <- [900_000, 1_100_000, 4_000_000, 7_900_000] do
        assert {422, _} = post(ctx, "/yaml", json_body(size)), "#{size} bytes"
      end
    end

    test "JSON above 8 MB is refused", ctx do
      assert {413, "Something went wrong"} = post(ctx, "/yaml", json_body(8_100_000))
    end

    test "a list that takes more than 32 MB of memory to decode is refused", ctx do
      list = fn count ->
        Jason.encode!(%{env_vars: List.duplicate(%{name: "VARIABLE", value: "a value"}, count)})
      end

      assert {422, _} = post(ctx, "/yaml", list.(60_000))
      assert {413, _} = post(ctx, "/yaml", list.(200_000))
    end

    test "a form up to 8 MB is read, and refused above", ctx do
      form = "application/x-www-form-urlencoded"

      for size <- [900_000, 1_100_000, 7_900_000] do
        assert {422, _} = post(ctx, "/yaml", "a=" <> String.duplicate("x", size), form)
      end

      assert {413, _} = post(ctx, "/yaml", "a=" <> String.duplicate("x", 8_100_000), form)
    end
  end

  test "a header up to 4,000 bytes is read, and one of 8,000 is refused", ctx do
    long = fn size -> "application/json; x=" <> String.duplicate("a", size) end

    assert {422, _} = post(ctx, "/yaml", "{}", long.(4_000))
    assert {431, ""} = post(ctx, "/yaml", "{}", long.(8_000))
  end

  # the bodies aren't valid for the route: 422 says that they were read
  defp json_body(size), do: Jason.encode!(%{text: String.duplicate("a", size - 11)})

  defp post(ctx, path, body, content_type \\ "application/json") do
    {:ok, socket} =
      :gen_tcp.connect(~c"localhost", 4004, [:binary, active: false, packet: :http_bin])

    :gen_tcp.send(socket, [
      "POST #{path} HTTP/1.1\r\nhost: localhost\r\nconnection: close\r\n",
      "x-semaphore-org-id: #{@org_id}\r\nx-semaphore-user-id: #{ctx.user_id}\r\n",
      "content-type: #{content_type}\r\ncontent-length: #{byte_size(body)}\r\n\r\n"
    ])

    :gen_tcp.send(socket, body)
    {:ok, {:http_response, _, status, _}} = receive_line(socket)
    :ok = :inet.setopts(socket, packet: :httph_bin)
    body = receive_body(socket, 0)
    :gen_tcp.close(socket)
    {status, body}
  end

  defp receive_body(socket, length) do
    case receive_line(socket) do
      {:ok, {:http_header, _, :"Content-Length", _, value}} ->
        receive_body(socket, String.to_integer(value))

      {:ok, {:http_header, _, _, _, _}} ->
        receive_body(socket, length)

      {:ok, :http_eoh} ->
        :ok = :inet.setopts(socket, packet: :raw)
        if length > 0, do: socket |> :gen_tcp.recv(length, 30_000) |> elem(1), else: ""
    end
  end

  defp receive_line(socket) do
    :gen_tcp.recv(socket, 0, 30_000)
  end
end
