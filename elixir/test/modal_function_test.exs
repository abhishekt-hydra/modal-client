defmodule Modal.FunctionTest do
  use ExUnit.Case, async: true

  alias Modal.Client.FunctionGetResponse
  alias Modal.Client.FunctionHandleMetadata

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
