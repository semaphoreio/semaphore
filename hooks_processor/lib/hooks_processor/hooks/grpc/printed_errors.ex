require Protocol

# The API answers with the printed form of these structs, so fields that carry nothing are left out
Protocol.derive(Inspect, GRPC.RPCError, optional: [:details])
Protocol.derive(Inspect, InternalApi.Status, optional: [:__protobuf__])
