defmodule Modal.ConfigTest do
  use ExUnit.Case, async: false

  setup do
    env_vars = [
      "MODAL_CONFIG_PATH",
      "MODAL_PROFILE",
      "MODAL_SERVER_URL",
      "MODAL_TOKEN_ID",
      "MODAL_TOKEN_SECRET",
      "MODAL_ENVIRONMENT"
    ]

    old_env = Map.new(env_vars, &{&1, System.get_env(&1)})

    on_exit(fn ->
      Enum.each(old_env, fn
        {key, nil} -> System.delete_env(key)
        {key, value} -> System.put_env(key, value)
      end)
    end)

    Enum.each(env_vars, &System.delete_env/1)
    :ok
  end

  test "loads defaults when config file is absent" do
    path =
      Path.join(System.tmp_dir!(), "missing-modal-#{System.unique_integer([:positive])}.toml")

    assert {:ok, config} = Modal.Config.load(config_path: path)
    assert config.server_url == "https://api.modal.com:443"
    assert config.profile == "default"
    assert config.token_id == nil
  end

  test "loads active profile from toml file" do
    path =
      write_config("""
      [default]
      token_id = "ak-default"
      token_secret = "as-default"

      [dev]
      active = true
      server_url = "https://example.test:444"
      token_id = "ak-dev"
      token_secret = "as-dev"
      environment = "staging"
      """)

    assert {:ok, config} = Modal.Config.load(config_path: path)
    assert config.profile == "dev"
    assert config.server_url == "https://example.test:444"
    assert config.token_id == "ak-dev"
    assert config.token_secret == "as-dev"
    assert config.environment == "staging"
  end

  test "environment variables override toml file" do
    path =
      write_config("""
      [default]
      server_url = "https://file.test"
      token_id = "ak-file"
      token_secret = "as-file"
      """)

    System.put_env("MODAL_SERVER_URL", "http://localhost:50051")
    System.put_env("MODAL_TOKEN_ID", "ak-env")
    System.put_env("MODAL_TOKEN_SECRET", "as-env")

    assert {:ok, config} = Modal.Config.load(config_path: path)
    assert config.server_url == "http://localhost:50051"
    assert config.token_id == "ak-env"
    assert config.token_secret == "as-env"
  end

  defp write_config(contents) do
    path = Path.join(System.tmp_dir!(), "modal-#{System.unique_integer([:positive])}.toml")
    File.write!(path, contents)
    path
  end
end
