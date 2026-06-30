defmodule Modal.Config do
  @moduledoc """
  Runtime configuration loading for the Modal Elixir SDK.

  Values are resolved in the same order as the Python and TypeScript clients:

    1. `MODAL_*` environment variables.
    2. The active or selected profile in `~/.modal.toml`.
    3. Built-in defaults.
  """

  @default_server_url "https://api.modal.com:443"

  defstruct server_url: @default_server_url,
            token_id: nil,
            token_secret: nil,
            environment: nil,
            profile: nil

  @type t :: %__MODULE__{
          server_url: String.t(),
          token_id: String.t() | nil,
          token_secret: String.t() | nil,
          environment: String.t() | nil,
          profile: String.t() | nil
        }

  @doc "Load Modal configuration from the process environment and config file."
  @spec load(keyword()) :: {:ok, t()} | {:error, term()}
  def load(opts \\ []) do
    config_path = Keyword.get(opts, :config_path) || config_path()
    requested_profile = Keyword.get(opts, :profile) || env("MODAL_PROFILE")

    with {:ok, file_config} <- read_config_file(config_path) do
      profile_name = requested_profile || active_profile(file_config) || "default"
      profile_config = Map.get(file_config, profile_name, %{})

      {:ok,
       %__MODULE__{
         server_url:
           first_present([
             env("MODAL_SERVER_URL"),
             get(profile_config, "server_url"),
             @default_server_url
           ]),
         token_id: first_present([env("MODAL_TOKEN_ID"), get(profile_config, "token_id")]),
         token_secret:
           first_present([env("MODAL_TOKEN_SECRET"), get(profile_config, "token_secret")]),
         environment:
           first_present([env("MODAL_ENVIRONMENT"), get(profile_config, "environment")]),
         profile: profile_name
       }}
    end
  end

  @spec load!(keyword()) :: t()
  def load!(opts \\ []) do
    case load(opts) do
      {:ok, config} -> config
      {:error, reason} -> raise ArgumentError, "could not load Modal config: #{inspect(reason)}"
    end
  end

  @spec config_path() :: String.t()
  def config_path do
    env("MODAL_CONFIG_PATH") || Path.join(System.user_home!(), ".modal.toml")
  end

  defp read_config_file(path) do
    if File.exists?(path) do
      Toml.decode_file(path)
    else
      {:ok, %{}}
    end
  end

  defp active_profile(config) do
    Enum.find_value(config, fn {name, values} ->
      if get(values, "active") == true, do: name
    end)
  end

  defp get(map, key) when is_map(map) do
    Map.get(map, key) || Map.get(map, String.to_atom(key))
  end

  defp get(_, _), do: nil

  defp env(name) do
    case System.get_env(name) do
      nil -> nil
      "" -> nil
      value -> value
    end
  end

  defp first_present(values) do
    Enum.find(values, fn value -> value not in [nil, ""] end)
  end
end
