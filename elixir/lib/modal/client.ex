defmodule Modal.Client do
  @moduledoc """
  Minimal Modal gRPC client.

  v0.1 supports loading credentials from the environment/config file and calling
  `ClientHello` against Modal's control plane.
  """

  alias Modal.Config
  alias Modal.Client.ModalClient.Stub

  @version Mix.Project.config()[:version]
  @client_type_libmodal 7
  @modal_compat_version "1.0.0"

  defstruct [:channel, :config, :metadata]

  @type t :: %__MODULE__{
          channel: GRPC.Channel.t(),
          config: Config.t(),
          metadata: [{String.t(), String.t()}]
        }

  @doc "Create a Modal client from environment and `~/.modal.toml` configuration."
  @spec from_env(keyword()) :: {:ok, t()} | {:error, term()}
  def from_env(opts \\ []) do
    with {:ok, config} <- Config.load(opts),
         :ok <- validate_credentials(config),
         {:ok, channel} <- connect(config) do
      metadata = metadata(config)
      {:ok, %__MODULE__{channel: channel, config: config, metadata: metadata}}
    end
  end

  @doc "Call Modal's ClientHello RPC to verify connectivity and credentials."
  @spec hello(t()) :: :ok | {:error, term()}
  def hello(%__MODULE__{} = client) do
    request = %Google.Protobuf.Empty{}

    case Stub.client_hello(client.channel, request, metadata: client.metadata) do
      {:ok, _response} -> :ok
      {:error, error} -> {:error, error}
    end
  end

  @doc "Resolve an environment override against the client default."
  @spec environment_name(t(), String.t() | nil) :: String.t()
  def environment_name(%__MODULE__{config: config}, override \\ nil) do
    override || config.environment || ""
  end

  @doc "Close the underlying gRPC channel."
  @spec close(t()) :: :ok | {:error, term()}
  def close(%__MODULE__{channel: channel}) do
    case GRPC.Stub.disconnect(channel) do
      {:ok, _channel} -> :ok
      {:error, reason} -> {:error, reason}
    end
  end

  defp validate_credentials(%Config{token_id: token_id, token_secret: token_secret}) do
    if present?(token_id) and present?(token_secret) do
      :ok
    else
      {:error, :missing_credentials}
    end
  end

  defp connect(%Config{server_url: server_url}) do
    with {:ok, target, secure?} <- grpc_target(server_url) do
      opts = [
        adapter: GRPC.Client.Adapters.Mint,
        adapter_opts: [client_settings: [initial_window_size: 64 * 1024 * 1024]],
        headers: []
      ]

      opts = if secure?, do: Keyword.put(opts, :cred, tls_credential()), else: opts
      GRPC.Stub.connect(target, opts)
    end
  end

  @doc false
  @spec grpc_target(String.t()) :: {:ok, String.t(), boolean()} | {:error, term()}
  def grpc_target(server_url) when is_binary(server_url) do
    uri = URI.parse(server_url)

    cond do
      uri.scheme in ["http", "https"] and is_binary(uri.host) ->
        secure? = uri.scheme == "https"
        port = uri.port || if(secure?, do: 443, else: 80)
        {:ok, "#{uri.host}:#{port}", secure?}

      uri.scheme == nil and is_binary(uri.path) and uri.path != "" ->
        {:ok, uri.path, false}

      true ->
        {:error, {:invalid_server_url, server_url}}
    end
  end

  defp tls_credential do
    GRPC.Credential.new(
      ssl: [
        verify: :verify_peer,
        cacertfile: CAStore.file_path(),
        depth: 99
      ]
    )
  end

  defp metadata(%Config{} = config) do
    [
      {"x-modal-client-version", @modal_compat_version},
      {"x-modal-client-type", Integer.to_string(@client_type_libmodal)},
      {"x-modal-libmodal-version", "modal-elixir/" <> @version},
      {"x-modal-token-id", config.token_id},
      {"x-modal-token-secret", config.token_secret},
      {"x-modal-platform", platform()},
      {"x-modal-node", node_name()}
    ]
  end

  defp platform do
    otp = :erlang.system_info(:otp_release) |> List.to_string()
    system = :os.type() |> Tuple.to_list() |> Enum.join("-")
    URI.encode("elixir-#{System.version()}-otp-#{otp}-#{system}")
  end

  defp node_name do
    :inet.gethostname()
    |> case do
      {:ok, hostname} -> hostname |> List.to_string() |> URI.encode()
      _ -> "unknown"
    end
  end

  defp present?(value), do: is_binary(value) and value != ""
end
