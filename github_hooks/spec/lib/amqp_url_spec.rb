require "spec_helper"

RSpec.describe AmqpUrl do
  describe ".for_ruby_client" do
    {
      "amqp://user:pass@rabbitmq:5672?verify=verify_none" => "amqp://user:pass@rabbitmq:5672",
      "amqp://user:p%2B%40ss@rabbitmq:5672/vhost?verify=verify_none&heartbeat=30" => "amqp://user:p%2B%40ss@rabbitmq:5672/vhost?heartbeat=30",
      "amqp://user:pass@rabbitmq:5672?fail_if_no_peer_cert=false&cacertfile=%2Fca.pem&certfile=c&keyfile=k" => "amqp://user:pass@rabbitmq:5672",
      "AMQP://user:pass@rabbitmq:5672?verify=verify_none" => "AMQP://user:pass@rabbitmq:5672",
      "amqp://user:pass@rabbitmq:5672?heartbeat=30" => "amqp://user:pass@rabbitmq:5672?heartbeat=30",
      "amqp://rabbitmq:5672" => "amqp://rabbitmq:5672",
      "amqps://user:pass@rabbitmq:5671?verify=verify_none" => "amqps://user:pass@rabbitmq:5671?verify=verify_none"
    }.each do |url, expected|
      it "turns #{url} into #{expected}" do
        expect(described_class.for_ruby_client(url)).to eq(expected)
      end
    end

    it "leaves a missing URL alone" do
      expect(described_class.for_ruby_client(nil)).to be_nil
    end

    it "gives the AMQP client a URL it accepts, with the credentials it was given" do
      url = described_class.for_ruby_client("amqp://user:p%2Bss@rabbitmq:5672?verify=verify_none&heartbeat=30")

      expect { Bunny.new(url) }.not_to raise_error
      expect(AMQ::URI.parse(url)).to include(:user => "user", :pass => "p+ss", :host => "rabbitmq", :heartbeat => 30)
    end

    it "fails without the cleanup, as the shared URL does" do
      expect { Bunny.new("amqp://user:pass@rabbitmq:5672?verify=verify_none") }.to raise_error(ArgumentError, /amqps/)
    end
  end
end
