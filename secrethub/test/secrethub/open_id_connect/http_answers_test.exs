defmodule Secrethub.OpenIDConnect.HttpAnswersTest do
  @moduledoc "Status, headers and body of each path, read from the socket without a library."

  use Secrethub.DataCase

  @port Application.compile_env!(:secrethub, :openid_connect_http_port)
  @configuration "/.well-known/openid-configuration"

  setup do
    Support.FakeServices.enable_features([])
  end

  test "each path has its status and headers" do
    for {request, status, headers, body} <- [
          {"GET /", "200 OK", %{}, ""},
          {"GET /is_alive", "200 OK", %{}, ""},
          {"GET /is_alive?a=%C3%A9&b&=", "200 OK", %{}, ""},
          {"GET /is_alive?%zz", "200 OK", %{}, ""},
          {"GET /nothing", "404 Not Found", %{}, "Not found"},
          {"GET /%zz", "404 Not Found", %{}, "Not found"},
          {"POST /", "404 Not Found", %{}, "Not found"},
          {"OPTIONS /.well-known/jwks", "404 Not Found", %{}, "Not found"}
        ] do
      assert {^status, answer_headers, ^body} = get(request)

      assert Map.drop(answer_headers, ["date"]) ==
               Map.merge(headers, %{
                 "cache-control" => "max-age=0, private, must-revalidate",
                 "content-length" => to_string(byte_size(body)),
                 "server" => "Cowboy"
               })
    end
  end

  test "a query that isn't text is an error of the server" do
    assert {"500 Internal Server Error", %{"content-length" => "0"}, ""} =
             get("GET /is_alive?a=%E9")
  end

  test "keys and configuration are JSON that can be cached" do
    for path <- ["/.well-known/jwks", "/.well-known/jwks.json", @configuration] do
      assert {"200 OK", headers, body} = get("GET #{path}")

      assert Map.drop(headers, ["date"]) == %{
               "cache-control" => "max-age=900, public, must-revalidate",
               "content-length" => to_string(byte_size(body)),
               "content-type" => "application/json; charset=utf-8",
               "server" => "Cowboy"
             }

      # Text keys, in the order of the alphabet
      assert body == body |> Poison.decode!() |> Poison.encode!()
    end
  end

  test "the configuration has these entries" do
    {_, _, body} = get("GET #{@configuration}", "x-semaphore-org-username: org\r\n")
    configuration = Poison.decode!(body)
    {claims, rest} = Map.pop!(configuration, "claims_supported")

    assert rest == %{
             "issuer" => "https://org.localhost",
             "jwks_uri" => "https://org.localhost/.well-known/jwks.json",
             "subject_types_supported" => ["public", "pairwise"],
             "response_types_supported" => ["id_token"],
             "id_token_signing_alg_values_supported" => ["RS256"],
             "scopes_supported" => ["openid"]
           }

    assert claims ==
             ~w(jti sub sub127 aud iss exp nbf iat org_id prj_id wf_id ppl_id job_id repo actor) ++
               ~w(tag ref ref_type branch pr job_type pr_branch repo_slug trg)
  end

  test "each published key has these entries, the newest key first" do
    {_, _, body} = get("GET /.well-known/jwks")
    assert %{"keys" => [_, _] = keys} = Poison.decode!(body)

    for key <- keys do
      assert %{"e" => "AQAB", "kid" => kid, "kty" => "RSA", "n" => modulus} = key
      assert map_size(key) == 4
      assert kid == :md5 |> :crypto.hash(modulus) |> Base.encode16(case: :lower)
    end

    assert hd(keys)["kid"] == Secrethub.OpenIDConnect.KeyManager.active_key(:openid_keys).id
  end

  test "long addresses and headers are refused" do
    assert {"200 OK", _, _} = get("GET /is_alive?" <> String.duplicate("a", 7_900))
    assert {"414 " <> _, _, _} = get("GET /is_alive?" <> String.duplicate("a", 9_000))

    assert {"200 OK", _, _} = get("GET /is_alive", "x: #{String.duplicate("a", 4_000)}\r\n")
    assert {"431 " <> _, _, _} = get("GET /is_alive", "x: #{String.duplicate("a", 6_000)}\r\n")
  end

  defp get(request, headers \\ "") do
    {:ok, socket} = :gen_tcp.connect({127, 0, 0, 1}, @port, [:binary, active: false])

    :ok =
      :gen_tcp.send(
        socket,
        "#{request} HTTP/1.1\r\nhost: org.localhost\r\n#{headers}connection: close\r\n\r\n"
      )

    [head, body] = read(socket, "")
    :gen_tcp.close(socket)
    ["HTTP/1.1 " <> status | _] = String.split(head, "\r\n")

    {status, head |> headers() |> Map.delete("connection"), body}
  end

  defp read(socket, answer) do
    with [head, body] <- String.split(answer, "\r\n\r\n", parts: 2),
         true <- to_string(byte_size(body)) == headers(head)["content-length"] do
      [head, body]
    else
      _incomplete ->
        {:ok, more} = :gen_tcp.recv(socket, 0, 5_000)
        read(socket, answer <> more)
    end
  end

  defp headers(head) do
    [_status | headers] = String.split(head, "\r\n")
    Map.new(headers, fn header -> header |> String.split(": ", parts: 2) |> List.to_tuple() end)
  end
end
