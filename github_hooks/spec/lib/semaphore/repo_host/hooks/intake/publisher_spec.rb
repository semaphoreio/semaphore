require "spec_helper"

RSpec.describe Semaphore::RepoHost::Hooks::Intake::Publisher do
  include IntakeQueueHelper

  let(:project) { FactoryBot.create(:project) }
  let(:webhook_class) { Semaphore::RepoHost::Hooks::Intake::Webhook }

  before { purge_intake_queues }
  after { described_class.disconnect }

  it "stores the hook in the tackle consumer's queue as a persistent message" do
    webhook = build_intake_webhook(project, :body => "payload=%7B%22caf%C3%A9%22%7D")

    described_class.publish([webhook])

    properties, body = pop_intake_message
    expect(properties.delivery_mode).to eq(2)
    expect(body.bytes).to eq(webhook.to_message.bytes)
    expect(webhook_class.from_message(body)).to have_attributes(:workflow_id => webhook.workflow_id, :body => webhook.body)
  end

  it "stores every hook of a request" do
    described_class.publish([build_intake_webhook(project), build_intake_webhook(project)])

    expect(Array.new(3) { pop_intake_message }.compact.size).to eq(2)
  end

  it "keeps a hook accepted before any consumer declared its queue" do
    with_intake_channel { |channel| [intake_queue, intake_delay_queue, intake_dead_queue].each { |queue| channel.queue_delete(queue) } }

    described_class.publish([build_intake_webhook(project)])

    expect(pop_intake_message).to be_present
  end

  it "fails when no queue is bound to take the hook" do
    described_class.publish([build_intake_webhook(project)])
    with_intake_channel { |channel| channel.queue_delete(intake_queue) }

    expect { described_class.publish([build_intake_webhook(project)]) }.to raise_error(described_class::Error, /route/)
  end

  it "fails when the broker refuses to store a hook" do
    refusing_queue = "intake-refuses-#{SecureRandom.hex(4)}"
    with_intake_channel do |channel|
      channel.queue(refusing_queue, :arguments => { "x-max-length" => 0, "x-overflow" => "reject-publish" })
             .bind(Semaphore::RepoHost::Hooks::Intake::EXCHANGE, :routing_key => Semaphore::RepoHost::Hooks::Intake::ROUTING_KEY)
    end

    expect { described_class.publish([build_intake_webhook(project)]) }.to raise_error(described_class::Error, /confirm/)
  ensure
    with_intake_channel { |channel| channel.queue_delete(refusing_queue) }
  end

  it "fails when the broker does not confirm in time" do
    allow_any_instance_of(Bunny::Channel).to receive(:wait_for_confirms).and_raise(Timeout::Error)

    expect { described_class.publish([build_intake_webhook(project)]) }.to raise_error(described_class::Error, /Timeout::Error/)
  end

  it "keeps a lost broker connection out of the thread that opened it, and reconnects on the next publish" do
    broker = URI(App.amqp_url)
    proxy = BrokerProxy.new(broker.host, broker.port || 5672)
    allow(App).to receive(:amqp_url).and_return(proxy.url(broker.to_s))
    first, second = Array.new(2) { build_intake_webhook(project) }
    published = Queue.new
    raised = Queue.new

    opener = Thread.new do
      described_class.publish([first])
      published << true
      sleep(3)
    rescue Exception => e # rubocop:disable Lint/RescueException
      raised << e
    end
    expect(published.pop(:timeout => 10)).to be(true)

    proxy.cut_connections
    opener.join

    expect(raised).to be_empty
    described_class.publish([second])
    expect(intake_queue_depth).to eq(2)
  ensure
    proxy&.close
  end

  it "reconnects on the next publish after the broker closes the connection" do
    described_class.publish([build_intake_webhook(project)])
    session, channel, loss = %i[@session @channel @connection_loss].map { |name| described_class.instance_variable_get(name) }

    # A second channel.open for an open channel is a connection error, so the broker closes the connection.
    session.send_frame(AMQ::Protocol::Channel::Open.encode(channel.id, ""))
    deadline = Time.current + 3
    sleep(0.01) until loss.occurred? || Time.current > deadline

    expect(loss.occurred?).to be(true)
    described_class.publish([build_intake_webhook(project)])
    expect(intake_queue_depth).to eq(2)
  end

  it "records a lost connection and returns nil from #raise, as Thread#raise does for Bunny's reader" do
    loss = described_class::ConnectionLoss.new

    expect(loss.raise(Bunny::NetworkFailure.new("lost", nil))).to be_nil
    expect(loss.occurred?).to be(true)
  end

  it "fails without publishing while the broker is blocking publishers" do
    allow_any_instance_of(Bunny::Session).to receive(:blocked?).and_return(true)

    expect { described_class.publish([build_intake_webhook(project)]) }.to raise_error(described_class::Error, /blocking/)
    expect(pop_intake_message).to be_nil
  end

  describe "after a failure" do
    def fail_to_publish
      allow(App).to receive(:amqp_url).and_return("amqp://127.0.0.1:1")
      expect { described_class.publish([build_intake_webhook(project)]) }.to raise_error(described_class::Error, /publishing failed/)
      allow(App).to receive(:amqp_url).and_call_original
    end

    def pass_time(duration)
      now = Process.clock_gettime(Process::CLOCK_MONOTONIC) + duration
      allow(described_class).to receive(:monotonic_now).and_return(now)
    end

    it "refuses hooks for a while even though the broker is back, then connects again" do
      fail_to_publish

      expect { described_class.publish([build_intake_webhook(project)]) }.to raise_error(described_class::Error, /seconds ago/)
      expect(intake_queue_depth).to eq(0)

      pass_time(described_class::RETRY_AFTER)
      2.times { described_class.publish([build_intake_webhook(project)]) }
      expect(intake_queue_depth).to eq(2)
    end

    it "keeps refusing the other requests while one tries the broker again" do
      fail_to_publish
      pass_time(described_class::RETRY_AFTER)
      trying = Queue.new
      answer = Queue.new
      allow(described_class).to receive(:publish_confirmed) do
        trying << true
        answer.pop(:timeout => 2)
      end

      first = Thread.new { described_class.publish([]) }
      trying.pop
      expect { described_class.publish([]) }.to raise_error(described_class::Error, /seconds ago/)

      answer << true
      first.join
      answer << true
      expect { described_class.publish([]) }.not_to raise_error
    end
  end

  describe "with a broker that does not answer" do
    before { stub_const("#{described_class}::BROKER_TIMEOUT", 1.second) }

    def elapsed
      started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      yield
      Process.clock_gettime(Process::CLOCK_MONOTONIC) - started
    end

    it "gives up on the handshake after the timeout" do
      silent_broker = TCPServer.new("127.0.0.1", 0)
      allow(App).to receive(:amqp_url).and_return("amqp://127.0.0.1:#{silent_broker.addr[1]}")

      duration = elapsed do
        expect { described_class.publish([build_intake_webhook(project)]) }.to raise_error(described_class::Error)
      end

      expect(duration).to be < 5
    ensure
      silent_broker&.close
    end

    it "fails every waiting request within one timeout, and leaves no connection open" do
      broker = URI(App.amqp_url)
      proxy = BrokerProxy.new(broker.host, broker.port || 5672)
      allow(App).to receive(:amqp_url).and_return(proxy.url(broker.to_s))
      described_class.publish([build_intake_webhook(project)])
      webhooks = Array.new(4) { build_intake_webhook(project) }
      proxy.silence

      errors = nil
      duration = elapsed do
        errors = webhooks.map do |webhook|
          Thread.new do
            described_class.publish([webhook])
          rescue described_class::Error => e
            e
          end
        end.map(&:value)
      end

      expect(errors).to all(be_a(described_class::Error))
      expect(duration).to be < 3
      Timeout.timeout(5) { sleep(0.05) until proxy.open_connections.zero? }
    ensure
      proxy&.close
    end
  end
end
