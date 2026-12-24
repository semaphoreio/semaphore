defmodule Rbac.Okta.Saml.CertificateTest do
  @moduledoc """
  Which certificates an administrator can upload, and the fingerprint that is stored for each.
  A sign-in is accepted only when its certificate has the stored fingerprint.
  """

  use ExUnit.Case, async: true

  alias Rbac.Okta.Saml.Certificate
  alias Support.Okta.Saml.SignedResponse

  @accepted [
    {"other.crt", "C62BEDF93ECF36A8805CB7A6AF05DAA9C9325523"},
    {"email_in_subject.crt", "A30E8C18A23390E36FE72EC8E998599C35E96BCA"},
    {"sha1.crt", "1E7F75A9B9F3A218CF703A2DB4BA2CAC12BB13C6"},
    {"ec.crt", "3FF8A33588F4616070962D3F65F1E5174BEE0A90"},
    {"long_name.crt", "8E628E825B09B2FC27AE7000229D7F89256AA77D"},
    # its validity has ended
    {"../test_cert.crt", "2DDC2564FCD71742BF934D2A827DE3BAEC03C1E2"}
  ]

  test "the fingerprint of each kind of certificate" do
    for {file, fingerprint} <- @accepted do
      assert {file, fingerprint(read(file))} == {file, fingerprint}
    end
  end

  test "the way the text is written doesn't change the fingerprint" do
    pem = read("other.crt")
    expected = fingerprint(pem)

    for {name, text} <- [
          {"CRLF", String.replace(pem, "\n", "\r\n")},
          {"spaces at the end of lines", String.replace(pem, "\n", "  \n")},
          {"no line break at the end", String.trim(pem)},
          {"Base64 on one line", one_line("other.crt")}
        ] do
      assert {name, fingerprint(text)} == {name, expected}
    end
  end

  # The fingerprint is made from everything between the first header and the last footer.
  test "two certificates in one file get one fingerprint" do
    both = read("other.crt") <> read("ec.crt")

    assert fingerprint(both) == "E0399FEBE0ED6E4D4DC2D6BB009324062566FFA9"
    assert fingerprint(read("ec.crt") <> read("other.crt")) == :refused
  end

  test "what is refused" do
    pem = read("other.crt")

    for {name, text} <- [
          {"empty", ""},
          {"nothing", nil},
          {"other text", "garbage"},
          {"text that is not UTF-8", <<0xFF, 0xFE>>},
          {"no header", String.replace(pem, "-----BEGIN CERTIFICATE-----\n", "")},
          {"no footer", String.replace(pem, "-----END CERTIFICATE-----\n", "")},
          {"no line breaks", String.replace(pem, "\n", " ")},
          {"text before the header", "Subject: x\n" <> pem},
          {"text after the footer", pem <> "\nhello\n"},
          {"only the content", Base.encode64(der(pem))},
          {"without the armour", der(pem)},
          {"a private key", read("other_private.key")},
          {"a certificate and its key", pem <> read("other_private.key")},
          {"another content", armour("garbage")},
          {"no content", armour("")},
          {"cut in the middle", armour(binary_part(der(pem), 0, 400))}
        ] do
      assert {name, fingerprint(text)} == {name, :refused}
    end
  end

  defp fingerprint(text) do
    case Certificate.fingerprint(text) do
      {:ok, fingerprint} -> Base.encode16(fingerprint)
      {:error, :cert_decode_error} -> :refused
    end
  end

  defp read(file), do: SignedResponse.read("certificates/" <> file)

  defp der(pem) do
    [{:Certificate, der, _}] = :public_key.pem_decode(pem)
    der
  end

  defp one_line(file), do: file |> read() |> der() |> armour()

  defp armour(content) do
    "-----BEGIN CERTIFICATE-----\n#{Base.encode64(content)}\n-----END CERTIFICATE-----"
  end
end
