defmodule Support.Factories.OrganizationFeature do
  alias InternalApi.Feature.{Availability, Feature, OrganizationFeature}

  def build(type, %Availability{} = availability),
    do: %OrganizationFeature{feature: %Feature{type: type}, availability: availability}
end
