defmodule Auth.FeaturesTest do
  @moduledoc """
  Both sources of features: the feature service and a YAML file.
  """

  use ExUnit.Case

  alias InternalApi.Feature.{
    Availability,
    Feature,
    ListOrganizationFeaturesResponse,
    OrganizationFeature
  }

  setup do
    Cachex.reset(:grpc_api_cache)
    Cachex.reset(:feature_provider_cache)
    :ok
  end

  describe "feature service" do
    test "features and their states" do
      FunRegistry.set!(Fake.FeatureService, :list_organization_features, fn _, _ ->
        %ListOrganizationFeaturesResponse{
          organization_features: [
            feature("on", :ENABLED, 3),
            feature("zero", :ZERO_STATE, 0),
            feature("off", :HIDDEN, 0),
            # both values left out on the wire: state 0 is HIDDEN
            %OrganizationFeature{
              feature: %Feature{type: "unset"},
              availability: %Availability{}
            }
          ]
        }
      end)

      assert {:ok, [on, zero]} = Auth.FeatureHubProvider.provide_features("org")

      assert on == %FeatureProvider.Feature{
               type: "on",
               name: "name of on",
               description: "",
               quantity: 3,
               state: :enabled
             }

      assert {zero.type, zero.state} == {"zero", :zero_state}

      assert FeatureProvider.feature_enabled?(:on, param: "org")
      refute FeatureProvider.feature_enabled?(:zero, param: "org")
      refute FeatureProvider.feature_enabled?(:off, param: "org")
      refute FeatureProvider.feature_enabled?(:unknown, param: "org")
    end

    test "an error is returned and not kept" do
      FunRegistry.set!(Fake.FeatureService, :list_organization_features, fn _, _ ->
        raise GRPC.RPCError, status: :unavailable, message: "try later"
      end)

      assert {:error, %GRPC.RPCError{status: 14, message: "try later"}} =
               Auth.FeatureHubProvider.provide_features("org")

      FunRegistry.set!(Fake.FeatureService, :list_organization_features, fn _, _ ->
        %ListOrganizationFeaturesResponse{organization_features: [feature("on", :ENABLED, 1)]}
      end)

      assert {:ok, [%{type: "on"}]} = Auth.FeatureHubProvider.provide_features("org")
    end
  end

  test "YAML file" do
    path = Path.join(System.tmp_dir!(), "features-#{System.unique_integer([:positive])}.yml")
    on_exit(fn -> File.rm(path) end)

    File.write!(path, """
    # a comment
    no_settings:
    enabled_feature:
      enabled: true
    disabled_feature: {enabled: false}
    with_quantity:
      enabled: true
      quantity: 500
      name: "A name: with a colon"
      description: |
        Two
        lines
    quantity_as_text:
      quantity: "7"
    """)

    options = [yaml_path: path, agent_name: :features_test]
    start_supervised!({FeatureProvider.YamlProvider, options})
    {:ok, features} = FeatureProvider.YamlProvider.provide_features(nil, options)

    assert features |> Enum.map(&{&1.type, &1.state, &1.quantity, &1.name}) |> Enum.sort() == [
             {"disabled_feature", :disabled, 0, "Disabled feature"},
             {"enabled_feature", :enabled, 1, "Enabled feature"},
             {"no_settings", :enabled, 1, "No settings"},
             {"quantity_as_text", :enabled, 7, "Quantity as text"},
             {"with_quantity", :enabled, 500, "A name: with a colon"}
           ]

    assert Enum.find(features, &(&1.type == "with_quantity")).description == "Two\nlines\n"
  end

  defp feature(type, state, quantity) do
    %OrganizationFeature{
      feature: %Feature{type: type, name: "name of #{type}"},
      availability: %Availability{state: state, quantity: quantity}
    }
  end
end
