defmodule Modal.FunctionTest do
  use ExUnit.Case, async: true

  alias Modal.Client.FunctionGetResponse
  alias Modal.Client.FunctionHandleMetadata
  alias Modal.Client.GenericResult

  test "get_request builds FunctionGet request" do
    request = Modal.Function.get_request("my-app", "square", "dev")

    assert request.app_name == "my-app"
    assert request.object_tag == "square"
    assert request.environment_name == "dev"
  end

  test "from_get_response hydrates a function handle" do
    client = %Modal.Client{
      channel: nil,
      metadata: [],
      config: %Modal.Config{environment: "dev"}
    }

    metadata = %FunctionHandleMetadata{function_name: "square"}
    response = %FunctionGetResponse{function_id: "fu-123", handle_metadata: metadata}

    function = Modal.Function.from_get_response(client, "my-app", "square", "dev", response)

    assert function.client == client
    assert function.function_id == "fu-123"
    assert function.app_name == "my-app"
    assert function.name == "square"
    assert function.environment_name == "dev"
    assert function.handle_metadata == metadata
  end

  test "build_input encodes args and kwargs as CBOR" do
    input = Modal.Function.build_input([42], %{"scale" => 2})

    assert input.idx == 0
    assert input.input.data_format == :DATA_FORMAT_CBOR
    assert {:args, payload} = input.input.args_oneof
    assert {:ok, [[42], %{"scale" => 2}], ""} = CBOR.decode(payload)
  end

  test "build_map_request creates a synchronous unary request" do
    function = %Modal.Function{function_id: "fu-123"}
    input = Modal.Function.build_input([1], %{})

    request = Modal.Function.build_map_request(function, input)

    assert request.function_id == "fu-123"
    assert request.function_call_type == :FUNCTION_CALL_TYPE_UNARY
    assert request.function_call_invocation_type == :FUNCTION_CALL_INVOCATION_TYPE_SYNC
    assert request.pipelined_inputs == [input]
  end

  test "process_result decodes successful CBOR data" do
    result = %GenericResult{
      status: :GENERIC_STATUS_SUCCESS,
      data_oneof: {:data, CBOR.encode(1764)}
    }

    assert Modal.Function.process_result(result, :DATA_FORMAT_CBOR) == {:ok, 1764}
  end

  test "process_result maps remote statuses to errors" do
    assert {:error, {:function_timeout, "too slow"}} =
             Modal.Function.process_result(
               %GenericResult{status: :GENERIC_STATUS_TIMEOUT, exception: "too slow"},
               :DATA_FORMAT_CBOR
             )

    assert {:error, {:internal_failure, "lost"}} =
             Modal.Function.process_result(
               %GenericResult{status: :GENERIC_STATUS_INTERNAL_FAILURE, exception: "lost"},
               :DATA_FORMAT_CBOR
             )
  end

  test "from_name rejects Cls method dotted names before making RPC" do
    client = %Modal.Client{channel: nil, metadata: [], config: %Modal.Config{}}

    assert {:error, {:invalid_function_name, message}} =
             Modal.Function.from_name(client, "my-app", "Cls.method")

    assert message =~ "cannot retrieve Cls methods"
  end

  test "client environment_name prefers explicit override" do
    client = %Modal.Client{config: %Modal.Config{environment: "profile-env"}}

    assert Modal.Client.environment_name(client) == "profile-env"
    assert Modal.Client.environment_name(client, "override-env") == "override-env"
  end
end
