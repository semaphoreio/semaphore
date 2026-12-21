require "uri"

# The Ruby AMQP client accepts TLS options only on amqps URLs, while the shared AMQP URL
# can carry them on plain amqp URLs too. They are dropped there; everything else in the
# URL, credentials included, is kept byte for byte.
module AmqpUrl
  TLS_ONLY_OPTIONS = %w[verify fail_if_no_peer_cert cacertfile certfile keyfile].freeze

  def self.for_ruby_client(url)
    return url unless url.is_a?(String) && url.match?(%r{\Aamqp://}i)

    address, query = url.split("?", 2)
    return url if query.nil?

    kept = query.split("&").reject { |pair| TLS_ONLY_OPTIONS.include?(option_name(pair)) }
    kept.empty? ? address : "#{address}?#{kept.join("&")}"
  end

  def self.option_name(pair)
    URI.decode_www_form_component(pair.split("=", 2).first.to_s)
  rescue ArgumentError
    pair
  end

  private_class_method :option_name
end
