defmodule Rbac.Okta.Saml.SignInTest do
  @moduledoc """
  The answer to a sign-in as a browser gets it: status, headers and cookies.
  """

  use Rbac.RepoCase

  alias Support.Okta.Saml.SignedResponse

  @url "http://localhost:4001/okta/auth"

  setup do
    org = Ecto.UUID.generate()
    Support.Rbac.create_org_roles(org)

    {:ok, integration} =
      Support.Factories.OktaIntegration.insert(
        org_id: org,
        saml_issuer: "http://www.okta.com/exk207czditgMeFGI697"
      )

    user = %Rbac.FrontRepo.User{
      id: Ecto.UUID.generate(),
      email: "igor@example.com",
      name: "Igor",
      salt: "pepper"
    }

    {:ok, user} = Rbac.FrontRepo.insert(user)

    {:ok, _} =
      Rbac.Repo.insert(%Rbac.Repo.OktaUser{
        integration_id: integration.id,
        org_id: org,
        user_id: user.id,
        email: user.email,
        payload: %{},
        state: :processed
      })

    {:ok, org: org, user: user}
  end

  test "sets the session and leads to the welcome page", %{org: org, user: user} do
    answer = sign_in(org, SignedResponse.encode())

    assert {answer.status_code, answer.body} == {302, ""}
    assert headers(answer, "location") == ["https://me.localhost/account/welcome/okta"]

    assert [session, redirect] = answer |> headers("set-cookie") |> Enum.sort()

    assert redirect ==
             "semaphore_redirect_to=; path=/; expires=Thu, 01 Jan 1970 00:00:00 GMT; " <>
               "max-age=0; secure; HttpOnly; SameSite=Lax"

    assert ["_sxtesting_session=" <> value, attributes] = String.split(session, "; ", parts: 2)
    assert attributes == "path=/; domain=.localhost; secure; HttpOnly; SameSite=Lax"

    assert %{
             "id_provider" => "OKTA",
             "expires_at" => expires_at,
             "warden.user.user.key" => [[id], "pepper"]
           } = Rbac.Session.decrypt_cookie(value)

    assert id == user.id
    assert is_integer(expires_at) and expires_at > System.os_time(:second)
  end

  test "goes where the redirect cookie says, and keeps what is in the session", %{org: org} do
    secret = Application.fetch_env!(:rbac, :session_secret_key_base)
    target = :erlang.term_to_binary("https://org.localhost/projects?page=2")
    redirect = Plug.Crypto.encrypt(secret, "semaphore_redirect_to_cookie", target, max_age: 1800)
    session = Rbac.Session.encrypt_cookie(%{"ip_address" => "127.0.0.1"})
    cookies = "_sxtesting_session=#{session}; semaphore_redirect_to=#{redirect}"

    answer = sign_in(org, SignedResponse.encode(), Cookie: cookies)

    assert answer.status_code == 302
    assert headers(answer, "location") == ["https://org.localhost/projects?page=2"]

    assert ["_sxtesting_session=" <> session] =
             answer |> headers("set-cookie") |> Enum.reject(&String.starts_with?(&1, "sema"))

    [value | _] = String.split(session, "; ")

    assert %{"ip_address" => "127.0.0.1", "id_provider" => "OKTA"} =
             Rbac.Session.decrypt_cookie(value)
  end

  test "every refusal has the same answer and no cookie", %{org: org} do
    for body <- [
          SignedResponse.encode(email: "nobody@example.com"),
          SignedResponse.encode(audience: "https://other.localhost"),
          SignedResponse.encode(not_on_or_after: "2024-01-01T00:05:00Z"),
          SignedResponse.encode(sign: []),
          SignedResponse.encode(sign: [:assertion]),
          Base.encode64("<a>"),
          "garbage",
          ""
        ] do
      assert_refused(sign_in(org, body))
    end

    assert_refused(sign_in(Ecto.UUID.generate(), SignedResponse.encode()))
    assert_refused(HTTPoison.post!(@url, "", request_headers(org)))
  end

  defp assert_refused(answer) do
    assert {answer.status_code, answer.body} == {404, "Not found"}
    assert headers(answer, "content-type") == ["text/plain; charset=utf-8"]
    assert headers(answer, "set-cookie") == []
  end

  defp sign_in(org, response, headers \\ []) do
    body = URI.encode_query(%{"SAMLResponse" => response})
    HTTPoison.post!(@url, body, request_headers(org) ++ headers)
  end

  defp request_headers(org) do
    [
      "Content-Type": "application/x-www-form-urlencoded",
      "x-semaphore-org-id": org,
      "x-semaphore-org-username": "testing123"
    ]
  end

  defp headers(answer, name), do: for({key, value} <- answer.headers, key == name, do: value)
end
