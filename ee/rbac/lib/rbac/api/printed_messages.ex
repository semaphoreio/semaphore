# The protobuf library marks each of its structs with `__protobuf__: true`, and errors of the gRPC
# library have a new field for details. Both say nothing in a printed message or error, so this
# leaves them out: the lines in the log keep their form.
require Protocol

with_nested = fn with_nested, message, found ->
  if message in found do
    found
  else
    for {_number, %{embedded?: true, type: nested}} <- message.__message_props__().field_props,
        reduce: [message | found],
        do: (found -> with_nested.(with_nested, nested, found))
  end
end

# the calls of Rbac.Api.Organization, the only ones that print what they send and receive
messages =
  for {name, {request, _}, {response, _}, _options} <-
        InternalApi.Organization.OrganizationService.Service.__rpc_calls__(),
      name in [:Describe, :Update],
      message <- [request, response],
      reduce: [],
      do: (found -> with_nested.(with_nested, message, found))

for message <- messages do
  Protocol.derive(Inspect, message, optional: [:__protobuf__])
end

Protocol.derive(Inspect, GRPC.RPCError, optional: [:details])
