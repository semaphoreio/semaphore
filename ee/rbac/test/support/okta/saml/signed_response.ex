defmodule Support.Okta.Saml.SignedResponse do
  @moduledoc """
  Sign-in responses, written in the form that a signature covers (exclusive XML
  canonicalization) and signed without the library that checks them. Dates are fixed and the
  signatures are deterministic, so the same options always give the same bytes.
  """

  @dsig "http://www.w3.org/2000/09/xmldsig#"
  @exc_c14n "http://www.w3.org/2001/10/xml-exc-c14n#"
  @methods %{
    sha: {@dsig <> "rsa-sha1", @dsig <> "sha1"},
    sha256:
      {"http://www.w3.org/2001/04/xmldsig-more#rsa-sha256",
       "http://www.w3.org/2001/04/xmlenc#sha256"}
  }

  @defaults [
    email: "igor@example.com",
    attributes: [],
    recipient: "https://testing123.localhost/okta/auth",
    audience: "https://testing123.localhost",
    not_on_or_after: "2099-01-01T00:00:00.000Z",
    # between two elements, where identity providers put line breaks
    between: "",
    hash: :sha256,
    # which elements are signed: an Okta application signs both
    sign: [:assertion, :response],
    key: "test_private.key",
    certificate: "test_cert.crt"
  ]

  @doc "The value of the form field `SAMLResponse`."
  def encode(options \\ []), do: options |> xml() |> Base.encode64()

  def xml(options \\ []) do
    options = Keyword.validate!(options, @defaults)
    between = options[:between]

    status =
      ~s(<saml2p:Status><saml2p:StatusCode Value="urn:oasis:names:tc:SAML:2.0:status:Success">) <>
        ~s(</saml2p:StatusCode></saml2p:Status>)

    assertion = maybe_sign(assertion(options), "id-assertion", :assertion, options)

    [
      ~s(<saml2p:Response xmlns:saml2p="urn:oasis:names:tc:SAML:2.0:protocol") <>
        ~s( Destination="#{options[:recipient]}" ID="id-response") <>
        ~s( IssueInstant="2024-01-01T00:00:00.000Z" Version="2.0">) <> issuer(),
      status,
      assertion,
      "</saml2p:Response>"
    ]
    |> Enum.join(between)
    |> maybe_sign("id-response", :response, options)
  end

  defp assertion(options) do
    [
      ~s(<saml2:Assertion xmlns:saml2="urn:oasis:names:tc:SAML:2.0:assertion" ID="id-assertion") <>
        ~s( IssueInstant="2024-01-01T00:00:00.000Z" Version="2.0">) <> issuer(false),
      "<saml2:Subject>",
      ~s(<saml2:NameID Format="urn:oasis:names:tc:SAML:1.1:nameid-format:unspecified">) <>
        options[:email] <> "</saml2:NameID>",
      ~s(<saml2:SubjectConfirmation Method="urn:oasis:names:tc:SAML:2.0:cm:bearer">),
      ~s(<saml2:SubjectConfirmationData NotOnOrAfter="#{options[:not_on_or_after]}") <>
        ~s( Recipient="#{options[:recipient]}"></saml2:SubjectConfirmationData>),
      "</saml2:SubjectConfirmation>",
      "</saml2:Subject>",
      ~s(<saml2:Conditions NotBefore="2024-01-01T00:00:00.000Z") <>
        ~s( NotOnOrAfter="#{options[:not_on_or_after]}">),
      "<saml2:AudienceRestriction>",
      "<saml2:Audience>#{options[:audience]}</saml2:Audience>",
      "</saml2:AudienceRestriction>",
      "</saml2:Conditions>",
      attributes(options[:attributes], options[:between]),
      "</saml2:Assertion>"
    ]
    |> Enum.join(options[:between])
  end

  defp issuer(declare \\ true) do
    namespace = if declare, do: ~s( xmlns:saml2="urn:oasis:names:tc:SAML:2.0:assertion"), else: ""
    "<saml2:Issuer#{namespace}>http://www.okta.com/exk207czditgMeFGI697</saml2:Issuer>"
  end

  defp attributes([], _between), do: ""

  defp attributes(attributes, between) do
    content =
      Enum.map(attributes, fn {name, value} ->
        ~s(<saml2:Attribute Name="#{name}"><saml2:AttributeValue) <>
          ~s( xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance" xsi:type="xs:string">) <>
          value <> "</saml2:AttributeValue></saml2:Attribute>"
      end)

    Enum.join(
      ["<saml2:AttributeStatement>"] ++ content ++ ["</saml2:AttributeStatement>"],
      between
    )
  end

  defp maybe_sign(element, id, name, options) do
    if name in options[:sign], do: sign(element, id, options), else: element
  end

  # The signature goes behind the first issuer, as in the messages of identity providers.
  defp sign(element, id, options) do
    {signature_method, digest_method} = @methods[options[:hash]]

    signed_info =
      ~s(<ds:CanonicalizationMethod Algorithm="#{@exc_c14n}"></ds:CanonicalizationMethod>) <>
        ~s(<ds:SignatureMethod Algorithm="#{signature_method}"></ds:SignatureMethod>) <>
        ~s(<ds:Reference URI="##{id}"><ds:Transforms>) <>
        ~s(<ds:Transform Algorithm="#{@dsig}enveloped-signature"></ds:Transform>) <>
        ~s(<ds:Transform Algorithm="#{@exc_c14n}"></ds:Transform></ds:Transforms>) <>
        ~s(<ds:DigestMethod Algorithm="#{digest_method}"></ds:DigestMethod><ds:DigestValue>) <>
        Base.encode64(:crypto.hash(options[:hash], element)) <>
        "</ds:DigestValue></ds:Reference></ds:SignedInfo>"

    signature =
      ~s(<ds:SignedInfo xmlns:ds="#{@dsig}">)
      |> Kernel.<>(signed_info)
      |> :public_key.sign(options[:hash], key(options[:key]))
      |> Base.encode64()

    [start, rest] = String.split(element, "</saml2:Issuer>", parts: 2)

    start <>
      ~s(</saml2:Issuer><ds:Signature xmlns:ds="#{@dsig}"><ds:SignedInfo>) <>
      signed_info <>
      "<ds:SignatureValue>#{signature}</ds:SignatureValue><ds:KeyInfo><ds:X509Data>" <>
      "<ds:X509Certificate>#{der(options[:certificate])}</ds:X509Certificate>" <>
      "</ds:X509Data></ds:KeyInfo></ds:Signature>" <> rest
  end

  @doc "A certificate as it is written in a signature: Base64 on one line."
  def der(certificate) do
    [{:Certificate, der, _}] = certificate |> read() |> :public_key.pem_decode()
    Base.encode64(der)
  end

  def read(file), do: File.read!(Path.join(__DIR__, file))

  defp key(file) do
    [entry] = file |> read() |> :public_key.pem_decode()
    :public_key.pem_entry_decode(entry)
  end
end
