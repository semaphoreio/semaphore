module Semaphore::RepoHost::Hooks::Intake
  # Takes hooks off the queue with tackle, which acknowledges a hook once `handle` returns
  # and moves it to its delay queue when `handle` raises. A consumer that dies leaves the
  # hook with the broker; its workflow id makes a second delivery of a recorded hook a no-op.
  class Consumer
    # Recording a hook takes many times its size in memory, so hooks above this are taken one
    # at a time, and what one leaves behind is collected before the next.
    LARGE_HOOK = 1.megabyte

    def initialize(threads: (ENV["HOOKS_INTAKE_THREADS"].presence || 5).to_i, logger: Logger.new($stdout, :level => Logger::WARN))
      @threads = threads
      @logger = logger
      @large_hooks = Mutex.new
    end

    # Tackle takes one hook at a time per connection, so each thread holds its own.
    def run
      Logman.info("hook-intake-started", :threads => @threads)

      Array.new(@threads) do
        Thread.new do
          Thread.current.abort_on_exception = true
          consume
        end
      end.each(&:join)
    end

    def consume
      Tackle.consume(Semaphore::RepoHost::Hooks::Intake.consumer_options(:logger => @logger)) { |message| handle(message) }
    end

    def handle(message)
      webhook = Webhook.from_message(message)

      alone_if_large(message) do
        # Counted only once its turn has come, so a waiting hook is not blamed for the one before it.
        CrashLimit.enforce(webhook.workflow_id) do
          ActiveRecord::Base.connection_pool.with_connection { Processor.process(webhook) }
        end
      end
    rescue StandardError => e
      Watchman.increment("hooks.intake.failed")
      Logman.error("hook-intake-failed", :workflow_id => webhook&.workflow_id, :project_id => webhook&.project_id, :error => e.class.name)
      raise
    end

    private

    def alone_if_large(message)
      return yield if message.bytesize <= LARGE_HOOK

      @large_hooks.synchronize do
        yield
      ensure
        GC.start
      end
    end
  end
end
