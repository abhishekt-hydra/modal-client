defmodule Modal.Function do
  @moduledoc """
  Handle for an already-deployed Modal Function.

  v0.2 supports lookup by app/function name. Remote invocation is planned for a
  later phase.
  """

  alias Modal.Client
  alias Modal.Client.FunctionGetRequest
  alias Modal.Client.FunctionGetResponse
  alias Modal.Client.ModalClient.Stub

  defstruct [:client, :function_id, :app_name, :name, :environment_name, :handle_metadata]

  @type t :: %__MODULE__{
          client: Client.t(),
          function_id: String.t(),
          app_name: String.t(),
          name: String.t(),
          environment_name: String.t(),
          handle_metadata: struct() | nil
        }

  @doc """
  Look up a deployed Modal Function by app name and function name.

  Options:

    * `:environment` - Modal environment name. Defaults to the client's configured environment or `""`.
  """
  @spec from_name(Client.t(), String.t(), String.t(), keyword()) :: {:ok, t()} | {:error, term()}
  def from_name(%Client{} = client, app_name, name, opts \\ [])
      when is_binary(app_name) and is_binary(name) and is_list(opts) do
    with :ok <- validate_function_name(app_name, name) do
      environment_name = Client.environment_name(client, Keyword.get(opts, :environment))
      request = get_request(app_name, name, environment_name)

      case Stub.function_get(client.channel, request, metadata: client.metadata) do
        {:ok, response} ->
          {:ok, from_get_response(client, app_name, name, environment_name, response)}

        {:error, error} ->
          {:error, error}
      end
    end
  end

  @doc false
  @spec get_request(String.t(), String.t(), String.t()) :: FunctionGetRequest.t()
  def get_request(app_name, name, environment_name) do
    %FunctionGetRequest{
      app_name: app_name,
      object_tag: name,
      environment_name: environment_name
    }
  end

  @doc false
  @spec from_get_response(Client.t(), String.t(), String.t(), String.t(), FunctionGetResponse.t()) ::
          t()
  def from_get_response(
        %Client{} = client,
        app_name,
        name,
        environment_name,
        %FunctionGetResponse{} = response
      ) do
    %__MODULE__{
      client: client,
      function_id: response.function_id,
      app_name: app_name,
      name: name,
      environment_name: environment_name,
      handle_metadata: response.handle_metadata
    }
  end

  defp validate_function_name(app_name, name) do
    if String.contains?(name, ".") do
      [cls_name, method_name] = String.split(name, ".", parts: 2)

      {:error,
       {:invalid_function_name,
        "cannot retrieve Cls methods using Function.from_name/4; look up Cls #{app_name}/#{cls_name} and method #{method_name} instead"}}
    else
      :ok
    end
  end
end
