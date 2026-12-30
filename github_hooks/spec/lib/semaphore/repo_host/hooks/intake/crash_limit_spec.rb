require "spec_helper"

RSpec.describe Semaphore::RepoHost::Hooks::Intake::CrashLimit do
  let(:workflow_id) { SecureRandom.uuid }

  # A start whose process ended before the hook was done with, as a killed consumer leaves it.
  def unfinished_start(id = workflow_id)
    described_class.send(:count_start, id)
  end

  it "refuses a hook whose unfinished starts reached the limit, on later deliveries too" do
    described_class::MAX_UNFINISHED_STARTS.times { unfinished_start }
    started = 0

    2.times do
      expect { described_class.enforce(workflow_id) { started += 1 } }.to raise_error(described_class::Exceeded)
    end

    expect(started).to eq(0)
  end

  it "still processes a hook below the limit" do
    described_class::MAX_UNFINISHED_STARTS.times { unfinished_start("another-hook") }
    (described_class::MAX_UNFINISHED_STARTS - 1).times { unfinished_start }

    expect(described_class.enforce(workflow_id) { :processed }).to eq(:processed)
  end

  it "forgets the starts of a processed hook" do
    unfinished_start
    described_class.enforce(workflow_id) { :processed }

    expect(unfinished_start).to eq(1)
  end

  it "forgets the starts of a hook that raised, because tackle counts those" do
    unfinished_start
    expect { described_class.enforce(workflow_id) { raise ArgumentError } }.to raise_error(ArgumentError)

    expect(unfinished_start).to eq(1)
  end

  it "processes hooks when Redis cannot be reached" do
    allow(Sidekiq).to receive(:redis).and_raise(RedisClient::CannotConnectError)

    expect(described_class.enforce(workflow_id) { :processed }).to eq(:processed)
  end
end
