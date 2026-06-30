defmodule Modal.Function do
  @moduledoc """
  Handle for an already-deployed Modal Function.

  v0.3 supports lookup by app/function name and synchronous remote calls for
  small CBOR-compatible inputs and outputs.
  """

  alias Modal.Client
  alias Modal.Client.FunctionGetOutputsRequest
  alias Modal.Client.FunctionGetRequest
  alias Modal.Client.FunctionGetResponse
  alias Modal.Client.FunctionInput
  alias Modal.Client.FunctionMapRequest
  alias Modal.Client.FunctionPutInputsItem
  alias Modal.Client.GenericResult
  alias Modal.Client.ModalClient.Stub

  @outputs_timeout_seconds 55.0
  @grpc_timeout_ms 60_000
  @data_format_cbor :DATA_FORMAT_CBOR
  @function_call_type_unary :FUNCTION_CALL_TYPE_UNARY
  @function_call_invocation_type_sync :FUNCTION_CALL_INVOCATION_TYPE_SYNC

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

  @doc """
  Execute a deployed Modal Function and wait for one result.

  This v0.3 implementation supports small CBOR-compatible inputs/outputs. Blob
  payloads, input-plane calls, and retry-policy handling are planned follow-ups.
  """
  @spec remote(t(), list(), map(), keyword()) :: {:ok, term()} | {:error, term()}
  def remote(%__MODULE__{} = function, args \\ [], kwargs \\ %{}, opts \\ [])
      when is_list(args) and is_map(kwargs) and is_list(opts) do
    with :ok <- ensure_cbor_supported(function),
         {:ok, map_response} <- map_single_input(function, args, kwargs) do
      await_output(function, map_response.function_call_id, opts)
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

  @doc false
  @spec build_input(list(), map(), String.t() | nil) :: FunctionPutInputsItem.t()
  def build_input(args, kwargs, method_name \\ nil) when is_list(args) and is_map(kwargs) do
    %FunctionPutInputsItem{
      idx: 0,
      input: %FunctionInput{
        args_oneof: {:args, CBOR.encode([args, kwargs])},
        data_format: @data_format_cbor,
        method_name: method_name,
        final_input: false
      }
    }
  end

  @doc false
  @spec build_map_request(t(), FunctionPutInputsItem.t()) :: FunctionMapRequest.t()
  def build_map_request(%__MODULE__{} = function, %FunctionPutInputsItem{} = input) do
    %FunctionMapRequest{
      function_id: function.function_id,
      parent_input_id: "",
      function_call_type: @function_call_type_unary,
      function_call_invocation_type: @function_call_invocation_type_sync,
      pipelined_inputs: [input]
    }
  end

  @doc false
  @spec build_outputs_request(String.t(), float()) :: FunctionGetOutputsRequest.t()
  def build_outputs_request(function_call_id, timeout_seconds \\ @outputs_timeout_seconds) do
    %FunctionGetOutputsRequest{
      function_call_id: function_call_id,
      max_values: 1,
      timeout: timeout_seconds,
      last_entry_id: "0-0",
      clear_on_success: true,
      requested_at: System.system_time(:millisecond) / 1000
    }
  end

  @doc false
  @spec process_result(GenericResult.t(), atom()) :: {:ok, term()} | {:error, term()}
  def process_result(%GenericResult{} = result, data_format) do
    case result.status do
      :GENERIC_STATUS_SUCCESS ->
        decode_result_data(result, data_format)

      :GENERIC_STATUS_TIMEOUT ->
        {:error, {:function_timeout, result.exception}}

      :GENERIC_STATUS_INTERNAL_FAILURE ->
        {:error, {:internal_failure, result.exception}}

      status ->
        {:error, {:remote_error, status, result.exception, result.traceback}}
    end
  end

  defp map_single_input(%__MODULE__{} = function, args, kwargs) do
    method_name = method_name(function)
    request = build_map_request(function, build_input(args, kwargs, method_name))

    case Stub.function_map(function.client.channel, request, metadata: function.client.metadata) do
      {:ok, response} -> {:ok, response}
      {:error, error} -> {:error, error}
    end
  end

  defp await_output(%__MODULE__{} = function, function_call_id, opts) do
    timeout_seconds = Keyword.get(opts, :poll_timeout_seconds, @outputs_timeout_seconds)
    request = build_outputs_request(function_call_id, timeout_seconds)

    case Stub.function_get_outputs(function.client.channel, request,
           metadata: function.client.metadata,
           timeout: @grpc_timeout_ms
         ) do
      {:ok, %{outputs: [output | _]}} -> process_result(output.result, output.data_format)
      {:ok, _response} -> {:error, :timeout}
      {:error, error} -> {:error, error}
    end
  end

  defp decode_result_data(%GenericResult{data_oneof: {:data_blob_id, data_blob_id}}, _data_format) do
    {:error, {:unsupported_blob_output, data_blob_id}}
  end

  defp decode_result_data(%GenericResult{data_oneof: {:data, data}}, :DATA_FORMAT_CBOR)
       when is_binary(data) do
    case CBOR.decode(data) do
      {:ok, value, ""} -> {:ok, value}
      {:ok, value, rest} -> {:error, {:cbor_trailing_data, value, rest}}
      {:error, reason} -> {:error, {:cbor_decode_error, reason}}
    end
  end

  defp decode_result_data(_result, data_format),
    do: {:error, {:unsupported_data_format, data_format}}

  defp ensure_cbor_supported(%__MODULE__{handle_metadata: nil}), do: :ok

  defp ensure_cbor_supported(%__MODULE__{handle_metadata: metadata}) do
    supported = Map.get(metadata, :supported_input_formats, [])

    if supported == [] or @data_format_cbor in supported do
      :ok
    else
      {:error, {:unsupported_input_format, supported}}
    end
  end

  defp method_name(%__MODULE__{handle_metadata: nil}), do: nil

  defp method_name(%__MODULE__{handle_metadata: metadata}) do
    case Map.get(metadata, :use_method_name) do
      "" -> nil
      value -> value
    end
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
