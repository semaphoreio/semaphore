# Errors of the gRPC library have a field for details that is empty in most of them. A printed error
# leaves it out then, so the lines in the log keep their form.
require Protocol

Protocol.derive(Inspect, GRPC.RPCError, optional: [:details])
