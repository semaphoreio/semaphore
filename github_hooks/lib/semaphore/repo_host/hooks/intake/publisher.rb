module Semaphore::RepoHost::Hooks::Intake
  # Publishes hooks to the tackle consumer's exchange. Tackle.publish has no publisher
  # confirms, so this keeps one confirmed channel per process; publishing is serialized,
  # because a confirm wait covers everything outstanding on the channel.
  class Publisher
    Error = Class.new(StandardError)

    # Bounds each step that waits for the broker.
    BROKER_TIMEOUT = 3.seconds
    # After a failure publishing is refused at once for this long, then one request tries again
    # while the others are still refused, so a silent broker cannot hold up every web thread.
    RETRY_AFTER = 10.seconds

    # Bunny reports a lost connection by calling #raise on the session's error handler, by
    # default the thread that opened the session: a request thread busy with other work by
    # then. This handler only records the loss, and the next publish reconnects.
    class ConnectionLoss
      def initialize
        @mutex = Mutex.new
        @occurred = false
      end

      # Returns nil like Thread#raise, which Bunny's reader relies on.
      def raise(*)
        @mutex.synchronize { @occurred = true }
        nil
      end

      def occurred?
        @mutex.synchronize { @occurred }
      end
    end

    @mutex = Mutex.new

    class << self
      # Returns once the broker has stored every webhook in the intake queue; raises Error otherwise.
      def publish(webhooks)
        refuse_after_failure

        @mutex.synchronize do
          # The request that held the lock may have failed, or this one may be the next to try.
          refuse_after_failure
          @failed_at &&= monotonic_now
          publish_confirmed(webhooks)
          @failed_at = nil
        end
      end

      def disconnect
        @mutex.synchronize do
          close
          @failed_at = nil
        end
      end

      private

      def refuse_after_failure
        failed_at = @failed_at
        return if failed_at.nil? || monotonic_now - failed_at >= RETRY_AFTER

        raise Error, "the broker failed less than #{RETRY_AFTER.to_i} seconds ago"
      end

      def monotonic_now
        Process.clock_gettime(Process::CLOCK_MONOTONIC)
      end

      def publish_confirmed(webhooks)
        exchange = open_exchange
        raise Error, "the broker is blocking publishers" if @session.blocked?

        @returned.clear
        webhooks.each do |webhook|
          exchange.publish(webhook.to_message, :routing_key => ROUTING_KEY, :persistent => true, :mandatory => true,
                                               :message_id => webhook.workflow_id)
        end

        raise Error, "the broker did not confirm every hook" unless @channel.wait_for_confirms
        raise Error, "the broker could not route every hook" if @returned.any?
      rescue StandardError => e
        @failed_at = monotonic_now
        close
        raise e if e.is_a?(Error)

        raise Error, "publishing failed: #{e.class.name}"
      end

      def open_exchange
        forget_connection if @pid != Process.pid
        return @exchange if @channel&.open? && !@connection_loss.occurred?

        close
        @pid = Process.pid
        @connection_loss = ConnectionLoss.new
        # Bunny's own recovery stays off after a network failure and after a close sent by the broker,
        # so every lost connection reaches ConnectionLoss and the next publish reconnects. The read
        # timeout applies to the handshake; after it Bunny derives its own from the heartbeat.
        @session = Bunny.new(App.amqp_url, :automatically_recover => false,
                                           :recover_from_connection_close => false,
                                           :session_error_handler => @connection_loss,
                                           :continuation_timeout => BROKER_TIMEOUT.in_milliseconds.to_i,
                                           :connection_timeout => BROKER_TIMEOUT.to_i,
                                           :read_timeout => BROKER_TIMEOUT.to_i,
                                           :write_timeout => BROKER_TIMEOUT.to_i)
        @session.start

        # Tackle declares the consumer's queues, so hooks accepted before a consumer first starts wait in them.
        options = Semaphore::RepoHost::Hooks::Intake.consumer_options(:connection => @session, :logger => Logger.new(nil))
        Tackle::Consumer.new(Tackle::Consumer::Params.new(options))

        @returned = []
        @channel = @session.create_channel
        @channel.confirm_select
        @exchange = @channel.direct(EXCHANGE, :durable => true)
        @exchange.on_return { |_info, properties, _body| @returned << properties.message_id }

        @exchange
      end

      # The transport goes first, so Bunny's close only cleans up locally. Otherwise it waits for
      # replies, and leaves the connection open when the broker does not send them.
      def close
        @session&.transport&.close
        @session&.close
      rescue StandardError
        nil
      ensure
        forget_connection
      end

      # A connection inherited from the parent process is the parent's to close.
      def forget_connection
        @session = nil
        @channel = nil
        @exchange = nil
        @connection_loss = nil
      end
    end
  end
end
