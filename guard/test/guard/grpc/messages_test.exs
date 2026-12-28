defmodule Guard.Grpc.MessagesTest do
  use ExUnit.Case, async: true

  alias Guard.Grpc.Messages
  alias InternalApi.Feature.{Availability, Machine, OrganizationMachine}
  alias InternalApi.Groups.ListGroupsRequest
  alias InternalApi.Projecthub.Project.Spec.Repository

  describe "check!" do
    test "returns a message whose fields have values of their types" do
      for message <- [
            %OrganizationMachine{},
            %OrganizationMachine{machine: %Machine{type: "e1", os_images: ["a", "b"]}},
            %OrganizationMachine{machine: %Machine{platform: :MAC}},
            %OrganizationMachine{machine: %Machine{platform: 1}},
            %OrganizationMachine{machine: %Machine{platform: 99}},
            %Availability{quantity: 7},
            %Repository{},
            %Repository{run_present: {:run, true}}
          ] do
        assert Messages.check!(message) == message
      end
    end

    test "raises for a missing value and for one of another type" do
      for {field, message} <- [
            {"Machine#type", %Machine{type: nil}},
            {"Machine#type", %Machine{type: 5}},
            {"Machine#type", %Machine{type: %{"a" => "b"}}},
            {"Machine#platform", %Machine{platform: nil}},
            {"Machine#platform", %Machine{platform: "MAC"}},
            {"Machine#platform", %Machine{platform: :WINDOWS_XP}},
            {"Machine#os_images", %Machine{os_images: nil}},
            {"Machine#os_images", %Machine{os_images: "a"}},
            {"Machine#os_images", %Machine{os_images: ["a", nil]}},
            {"Machine#type", %OrganizationMachine{machine: %Machine{type: nil}}},
            {"OrganizationMachine#machine", %OrganizationMachine{machine: %Availability{}}},
            {"OrganizationMachine#machine", %OrganizationMachine{machine: %{type: "e1"}}},
            {"Availability#quantity", %Availability{quantity: -1}},
            {"Availability#quantity", %Availability{quantity: 1.5}},
            {"Availability#quantity", %Availability{quantity: "1"}},
            {"Repository#public", %Repository{public: "true"}}
          ] do
        error = assert_raise Protobuf.InvalidError, fn -> Messages.check!(message) end
        assert String.ends_with?(error.message, "#{field} is invalid!")
      end

      assert_raise Protobuf.InvalidError, ":run of :run_present is invalid", fn ->
        Messages.check!(%Repository{run_present: {:run, "true"}})
      end
    end
  end

  test "a number that is too large for its type is sent without its upper bits" do
    for {large, sent} <- [
          {2_147_483_647, 2_147_483_647},
          {2_147_483_648, -2_147_483_648},
          {5_000_000_000, 705_032_704},
          {-2_147_483_649, 2_147_483_647}
        ] do
      message = Messages.check!(%ListGroupsRequest.Page{page_size: large})

      assert message == %ListGroupsRequest.Page{page_size: sent}
      assert message |> Messages.to_binary() |> Messages.decode(ListGroupsRequest.Page) == message
    end

    seconds = %Google.Protobuf.Timestamp{seconds: 99_999_999_999_999_999_999}
    message = Messages.check!(%InternalApi.User.UserDeleted{timestamp: seconds})
    assert message.timestamp.seconds == 7_766_279_631_452_241_919

    assert %{quantity: 0} = Messages.check!(%Availability{quantity: 2 ** 32})
  end

  describe "enums_to_numbers" do
    test "gives every enum its number, also in lists and in messages in the message" do
      message = %OrganizationMachine{
        machine: %Machine{platform: :MAC},
        availability: %Availability{state: :ENABLED}
      }

      result = Messages.enums_to_numbers(message)

      assert result.machine.platform == Machine.Platform.value(:MAC)
      assert result.availability.state == Availability.State.value(:ENABLED)
      assert Messages.enums_to_numbers(result) == result

      assert %Repository{run_on: [0, 1, 99]} =
               Messages.enums_to_numbers(%Repository{run_on: [:BRANCHES, :TAGS, 99]})
    end

    test "leaves everything else as it is" do
      message = %Availability{state: 1, quantity: 3}
      assert Messages.enums_to_numbers(message) == message

      message = %Repository{run_present: {:run, true}, url: "git@example.com:a/b.git"}
      result = Messages.enums_to_numbers(message)

      assert {result.run_present, result.url} == {message.run_present, message.url}
    end
  end

  test "text goes through as it comes, also if it isn't valid UTF-8" do
    text = <<"a", 0xFF, "b", 0xC3, "(">>
    message = %Machine{type: text, os_images: [text]}

    received = message |> Messages.to_binary() |> Messages.decode(Machine)
    assert {received.type, received.os_images} == {text, [text]}
  end
end
