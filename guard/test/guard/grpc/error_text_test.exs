defmodule Guard.Grpc.ErrorTextTest do
  use ExUnit.Case, async: true

  alias Guard.Grpc.ErrorText

  # What a client reads that doesn't decode the text
  test "the text leaves the server readable" do
    for {library, sent} <- [
          {"Page%20size%20can't%20exceed%20300", "Page size can't exceed 300"},
          {"name%20'%C5%BDut%20%F0%9F%9A%80'", "name 'Žut 🚀'"},
          {"50%25%20off", "50% off"},
          {"%2541%20and%20100%25", "%2541 and 100%"},
          {"a%09b%0Ac%00", "a\tb%0Ac%00"}
        ] do
      state = {[{:trailers, %{"grpc-status" => "9", "grpc-message" => library}}], :next}

      assert ErrorText.readable(state) ==
               {[{:trailers, %{"grpc-status" => "9", "grpc-message" => sent}}], :next}

      assert URI.decode(sent) == URI.decode(library)
    end
  end

  test "other commands are not changed" do
    state = {[{:headers, 200, %{"a" => "%20"}}, {:data, :nofin, "%20"}, :stop], :next}
    assert ErrorText.readable(state) == state
  end

  test "a printed error shows its details only when it has some" do
    error = %GRPC.RPCError{status: 5, message: "no"}

    assert inspect(error) == ~s(%GRPC.RPCError{status: 5, message: "no"})
    assert inspect(%{error | details: [1]}) =~ "details: [1]"
  end
end
