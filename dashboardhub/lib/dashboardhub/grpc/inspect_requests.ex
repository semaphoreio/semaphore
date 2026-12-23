# The protobuf library marks each of its structs with `__protobuf__: true`. This leaves the mark out
# where a request is printed, as it says nothing about the request.
require Protocol

for message <- [
      Semaphore.Dashboards.V1alpha.ListDashboardsRequest,
      Semaphore.Dashboards.V1alpha.GetDashboardRequest,
      InternalApi.Dashboardhub.RequestMeta,
      InternalApi.Dashboardhub.ListRequest,
      InternalApi.Dashboardhub.DescribeRequest
    ] do
  Protocol.derive(Inspect, message, optional: [:__protobuf__])
end
