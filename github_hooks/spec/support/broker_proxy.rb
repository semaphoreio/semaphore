require "socket"

# A TCP proxy in front of the test broker whose open connections can be cut, as a broker
# restart or a network reset would, and which can keep the broker's answers from the client.
class BrokerProxy
  def initialize(host, port)
    @upstream = [host, port]
    @server = TCPServer.new("127.0.0.1", 0)
    @sockets = []
    @silent = false
    @mutex = Mutex.new
    @acceptor = Thread.new { accept_connections }
  end

  def url(amqp_url)
    uri = URI(amqp_url)
    uri.host = "127.0.0.1"
    uri.port = @server.addr[1]
    uri.to_s
  end

  # Connections stay open and take what the client sends, but nothing comes back.
  def silence
    @silent = true
  end

  def open_connections
    @mutex.synchronize { @sockets.count { |socket| !socket.closed? } / 2 }
  end

  # shutdown reaches the peer even while a relay thread is blocked reading the socket.
  def cut_connections
    @mutex.synchronize do
      @sockets.each do |socket|
        socket.shutdown(Socket::SHUT_RDWR)
      rescue SystemCallError, IOError
        nil
      end
      @sockets.clear
    end
  end

  def close
    @server.close
    cut_connections
    @acceptor.join(2)
  end

  private

  def accept_connections
    loop { relay(@server.accept) }
  rescue IOError, Errno::EBADF
    nil
  end

  def relay(client)
    upstream = TCPSocket.new(*@upstream)
    @mutex.synchronize { @sockets.push(client, upstream) }

    [[client, upstream], [upstream, client]].each do |from, to|
      Thread.new do
        loop do
          data = from.readpartial(16_384)
          to.write(data) unless @silent && to == client
        end
      rescue IOError, SystemCallError
        nil
      ensure
        [from, to].each { |socket| socket.close unless socket.closed? }
      end
    end
  end
end
