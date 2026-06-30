defmodule Modal.ClientTest do
  use ExUnit.Case, async: false

  test "grpc_target converts http URLs to dns targets" do
    assert Modal.Client.grpc_target("https://api.modal.com") ==
             {:ok, "dns://api.modal.com:443", true}

    assert Modal.Client.grpc_target("http://localhost:50051") ==
             {:ok, "dns://localhost:50051", false}
  end

  test "from_env returns missing credentials before connecting" do
    path =
      Path.join(System.tmp_dir!(), "missing-modal-#{System.unique_integer([:positive])}.toml")

    assert Modal.Client.from_env(config_path: path) == {:error, :missing_credentials}
  end
end
