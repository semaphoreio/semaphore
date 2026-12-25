# The protobuf library marks each of its structs with `__protobuf__: true`. That says nothing in a
# printed request, so this leaves it out: the lines in the log keep their form.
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

services = [
  InternalApi.Organization.OrganizationService.Service,
  InternalApi.Projecthub.ProjectService.Service,
  InternalApi.Repository.RepositoryService.Service,
  InternalApi.RepositoryIntegrator.RepositoryIntegratorService.Service,
  InternalApi.ServiceAccount.ServiceAccountService.Service,
  InternalApi.User.UserService.Service
]

messages =
  for service <- services,
      {_name, {request, _}, {response, _}, _options} <- service.__rpc_calls__(),
      message <- [request, response],
      reduce: [],
      do: (found -> with_nested.(with_nested, message, found))

for message <- messages do
  Protocol.derive(Inspect, message, optional: [:__protobuf__])
end
