module Semaphore::RepoHost::Hooks::Intake
  # Tackle limits the retries of a hook whose processing raised. One that ends the consumer's
  # process is handed out again on every start instead, so its unfinished starts are counted
  # here; past the limit it raises, and tackle takes it out of the way of the other hooks.
  module CrashLimit
    Exceeded = Class.new(StandardError)

    MAX_UNFINISHED_STARTS = 3
    # Outlasts tackle's retries, after which the hook is in the dead queue.
    TTL = 1.day

    def self.enforce(workflow_id)
      raise Exceeded, "the consumer did not survive this hook" if count_start(workflow_id) > MAX_UNFINISHED_STARTS

      begin
        yield
      ensure
        forget(workflow_id)
      end
    end

    # Fails open: without Redis nothing is counted, and the hook is processed.
    def self.count_start(workflow_id)
      starts, = Sidekiq.redis do |redis|
        redis.pipelined do |pipeline|
          pipeline.call("INCR", key(workflow_id))
          pipeline.call("EXPIRE", key(workflow_id), TTL.to_i)
        end
      end

      starts
    rescue StandardError
      0
    end

    def self.forget(workflow_id)
      Sidekiq.redis { |redis| redis.call("DEL", key(workflow_id)) }
    rescue StandardError
      nil
    end

    def self.key(workflow_id)
      "github_hooks:intake:unfinished_starts:#{workflow_id}"
    end

    private_class_method :count_start, :forget, :key
  end
end
