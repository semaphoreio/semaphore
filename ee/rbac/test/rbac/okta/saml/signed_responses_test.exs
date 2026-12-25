defmodule Rbac.Okta.Saml.SignedResponsesTest do
  @moduledoc """
  Which sign-in responses are accepted, and what is read from them. The responses are not made
  by the library that checks them, so a change in how it signs and checks can't stay unseen.
  """

  use ExUnit.Case, async: true

  alias Rbac.Okta.Saml.{Certificate, PayloadParser}
  alias Support.Okta.Saml.SignedResponse

  @recipient "https://testing123.localhost/okta/auth"
  @audience "https://testing123.localhost"
  @okta "http://www.okta.com/exk207czditgMeFGI697"
  @jump_cloud "http://www.jumpcloud.com/exk207czditgMeFGI697"

  @other [key: "certificates/other_private.key", certificate: "certificates/other.crt"]

  describe "accepted" do
    test "responses that were signed by an older version" do
      attributes = %{
        "firstName" => ["zoe"],
        "lastName" => ["zar"],
        "member" => ["group2", "group1"],
        "role" => ["user"]
      }

      assert parse(SignedResponse.read("responses/both_signed.xml")) ==
               {:ok, "igor@example.com", attributes}

      assert parse(SignedResponse.read("responses/assertion_signed.xml"), @jump_cloud) ==
               {:ok, "igor@example.com", attributes}
    end

    test "both signatures, or only the one of the assertion, with SHA-1 and SHA-256" do
      for hash <- [:sha, :sha256] do
        both = SignedResponse.xml(hash: hash)
        assertion = SignedResponse.xml(hash: hash, sign: [:assertion])

        assert {hash, parse(both)} == {hash, {:ok, "igor@example.com", %{}}}
        assert {hash, parse(both, @jump_cloud)} == {hash, {:ok, "igor@example.com", %{}}}
        assert {hash, parse(assertion, @jump_cloud)} == {hash, {:ok, "igor@example.com", %{}}}
      end
    end

    test "line breaks, a declaration, comments between elements and a plain DOCTYPE" do
      attributes = [{"firstName", "Igor"}, {"lastName", "Example"}]
      expected = {:ok, "igor@example.com", %{"firstName" => ["igor"], "lastName" => ["example"]}}

      for between <- ["\n", "\n    ", "  "] do
        xml = SignedResponse.xml(between: between, attributes: attributes)
        assert {between, parse(xml)} == {between, expected}
      end

      xml = SignedResponse.xml(attributes: attributes)
      declaration = ~s(<?xml version="1.0" encoding="UTF-8"?>)

      assert parse(declaration <> "\n" <> xml) == expected
      assert parse(declaration <> "<!DOCTYPE Response>" <> xml) == expected

      assert parse(String.replace(xml, "<saml2:Subject>", "<!-- c --><saml2:Subject>")) ==
               expected
    end

    test "names, groups and emails that are not ASCII" do
      attributes = [
        {"firstName", "Željko"},
        {"lastName", "Müller-Lüdenscheidt 日本 🚀"},
        {"department", "R&amp;D &lt;core&gt;"},
        {"Größe", "x"},
        {"member", "/équipe/"}
      ]

      xml = SignedResponse.xml(email: "Jörg.Çelik@Example.COM", attributes: attributes)

      assert parse(xml) ==
               {:ok, "jörg.çelik@example.com",
                %{
                  "firstName" => ["željko"],
                  "lastName" => ["müller-Lüdenscheidt 日本 🚀"],
                  "department" => ["r&D <core>"],
                  "größe" => ["x"],
                  "member" => ["équipe"]
                }}
    end

    test "many groups keep their order, the last one first" do
      groups = for number <- 1..60, do: "group-#{number}"
      xml = SignedResponse.xml(attributes: Enum.map(groups, &{"member", &1}))

      assert parse(xml) == {:ok, "igor@example.com", %{"member" => Enum.reverse(groups)}}
    end

    test "attributes under a URI and an attribute without a value" do
      attributes = [
        {"http://schemas.xmlsoap.org/ws/2005/05/identity/claims/givenname", "Igor"},
        {"urn:oid:2.5.4.42", "Igor"},
        {"empty", ""}
      ]

      assert parse(SignedResponse.xml(attributes: attributes)) ==
               {:ok, "igor@example.com", %{"givenname" => ["igor"], "givenName" => ["igor"]}}
    end
  end

  # The reason is what the log shows. The person who signs in always gets the same answer.
  describe "refused" do
    test "text that was changed after signing" do
      signed = SignedResponse.xml(attributes: [{"role", "member"}])
      only_assertion = SignedResponse.xml(attributes: [{"role", "member"}], sign: [:assertion])

      for {from, to} <- [
            {"igor@example.com", "ivan@example.com"},
            {">member<", ">owner<"},
            {~s(NotOnOrAfter="2099), ~s(NotOnOrAfter="2199)},
            {~s(ID="id-assertion"), ~s(ID="id-other")},
            {"</saml2:Subject>", " </saml2:Subject>"}
          ] do
        assert {from, parse(String.replace(signed, from, to))} ==
                 {from, {:error, {:envelope, {:error, :bad_digest}}}}

        assert {from, parse(String.replace(only_assertion, from, to), @jump_cloud)} ==
                 {from, {:error, {:assertion, {:error, :bad_digest}}}}
      end
    end

    test "a signature that isn't made with the key of the stored certificate" do
      # the right certificate, the wrong key
      wrong_key = Keyword.take(@other, [:key])

      assert parse(SignedResponse.xml(wrong_key)) ==
               {:error, {:envelope, {:error, :bad_signature}}}

      assert parse(SignedResponse.xml(wrong_key ++ [sign: [:assertion]]), @jump_cloud) ==
               {:error, {:assertion, {:error, :bad_signature}}}

      # a correct signature with a certificate that nobody uploaded
      assert parse(SignedResponse.xml(@other)) ==
               {:error, {:envelope, {:error, :cert_not_accepted}}}

      assert parse(SignedResponse.xml(@other ++ [sign: [:assertion]]), @jump_cloud) ==
               {:error, {:assertion, {:error, :cert_not_accepted}}}
    end

    test "a signature that is missing, or that has another algorithm" do
      assert refused?(SignedResponse.xml(sign: []))
      assert refused?(SignedResponse.xml(sign: []), @jump_cloud)
      assert refused?(SignedResponse.xml(sign: [:assertion]))
      assert refused?(SignedResponse.xml(sign: [:response]))
      assert refused?(SignedResponse.xml(sign: [:response]), @jump_cloud)

      signed = SignedResponse.xml()
      assert refused?(String.replace(signed, "rsa-sha256", "rsa-sha512"))
      assert refused?(String.replace(signed, "rsa-sha256", "hmac-sha256"))
      assert refused?(String.replace(signed, "xml-exc-c14n#", "xml-c14n#"))
    end

    test "a response for somebody else, or one that has expired" do
      for {options, reason} <- [
            {[recipient: "https://other.localhost/okta/auth"], :bad_recipient},
            {[audience: "https://other.localhost"], :bad_audience},
            {[audience: @audience <> "/"], :bad_audience},
            {[not_on_or_after: "2024-01-01T00:05:00Z"], :stale_assertion},
            {[not_on_or_after: "2024-01-01T00:05:00.123456Z"], :stale_assertion}
          ] do
        assert {options, parse(SignedResponse.xml(options))} == {options, {:error, reason}}
      end
    end

    test "no assertion that can be read, or more than one" do
      signed = SignedResponse.xml()
      [assertion] = Regex.run(~r{<saml2:Assertion .*</saml2:Assertion>}s, signed)

      encrypted =
        "<saml2:EncryptedAssertion xmlns:saml2=\"urn:oasis:names:tc:SAML:2.0:assertion\">"

      for replacement <- [
            "",
            assertion <> assertion,
            encrypted <> "</saml2:EncryptedAssertion>",
            encrypted <> assertion <> "</saml2:EncryptedAssertion>"
          ] do
        xml = String.replace(signed, assertion, replacement)
        assert parse(xml) == {:error, :bad_assertion}
      end
    end

    test "a document type in a file, also when the signature is good" do
      signed = SignedResponse.xml()

      for id <- [
            ~s(SYSTEM "none.dtd"),
            ~s(SYSTEM "/none/none.dtd"),
            ~s(SYSTEM "file:///none/none.dtd"),
            ~s(SYSTEM "https://localhost/none.dtd"),
            ~s(PUBLIC "none" "none.dtd")
          ] do
        assert {id, refused?("<!DOCTYPE Response #{id}>" <> signed)} == {id, true}
      end

      # a web address and an empty one are ignored
      for id <- [~s(SYSTEM "http://localhost:1/none.dtd"), ~s(SYSTEM "")] do
        assert {id, refused?("<!DOCTYPE Response #{id}>" <> signed)} == {id, false}
      end
    end

    test "entities, and text that isn't XML" do
      signed = SignedResponse.xml()

      for xml <- [
            ~s(<!DOCTYPE Response [<!ENTITY a "b">]>) <> signed,
            String.replace(signed, "igor@", "&unknown;@"),
            String.replace(signed, "igor@", "igor<@"),
            String.slice(signed, 0, 2_000),
            "text" <> signed,
            "",
            "{}"
          ] do
        assert {:error, :invalid_xml, _} = parse(xml)
      end

      assert refused?(String.replace(signed, "igor@", <<0xE9, ?@>>))
    end
  end

  defp refused?(xml, issuer \\ @okta) do
    not match?({:ok, _, _}, parse(xml, issuer))
  rescue
    _ -> true
  end

  defp parse(xml, issuer \\ @okta) do
    {:ok, fingerprint} = Certificate.fingerprint(SignedResponse.read("test_cert.crt"))
    fingerprint = Base.encode64(fingerprint)
    integration = %{saml_issuer: issuer, saml_certificate_fingerprint: fingerprint}

    PayloadParser.parse(
      integration,
      %{"SAMLResponse" => Base.encode64(xml)},
      @recipient,
      @audience
    )
  end
end
