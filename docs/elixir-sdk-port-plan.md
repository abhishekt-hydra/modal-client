# Elixir Modal SDK Port Plan

Purpose: create an Elixir SDK for Modal, starting with the smallest complete useful feature and growing toward Python SDK equivalence.

Transport model from existing SDKs:

- Modal API: protobuf/gRPC over HTTP/2.
- Blob upload/download: normal HTTPS to presigned URLs.
- Sandbox command router: separate protobuf/gRPC over HTTP/2 endpoint with bearer JWT.
- No core SDK WebSocket/SSE transport.

We plan to use `Req` for ordinary HTTPS work, especially blob upload/download. gRPC needs separate evaluation because gRPC requires HTTP/2, binary protobuf framing, and response trailers.


## Current implementation status

Last updated: 2026-06-30.

### Done

- **v0.1 Client bootstrap and health check** — implemented in `103eda25` and live-fixed in `d8b2f288`.
  - `Modal.Client.from_env/0`
  - `Modal.Client.hello/1`
  - config loading from env and `~/.modal.toml`
  - gRPC/protobuf setup with `grpc` + Mint adapter
  - TLS verification through `castore`
- **v0.2 Function lookup** — implemented in `d8a8b1b4`.
  - `Modal.Function.from_name/4`
  - hydrated function handle with `function_id` and handle metadata
  - live lookup verified against `example-get-started/square`
- **v0.3 Synchronous small-payload function calls** — implemented in `269c0fb8`.
  - `Modal.Function.remote/4`
  - CBOR input encoding as `[args, kwargs]`
  - `FunctionMap` + `FunctionGetOutputs`
  - CBOR output decoding
  - live call verified: `square.remote(42) -> {:ok, 1764}`

### Pending / next

- **v0.4 Blob fallback for large inputs/outputs**.
  - `BlobCreate` / `BlobGet`
  - presigned HTTPS upload/download via `Req`
  - direct result support when `GenericResult.data_blob_id` is returned
- Better error mapping from gRPC errors into Modal-specific Elixir errors.
- Client retry/idempotency metadata equivalent to Python/JS.
- Input-plane calls with `AuthTokenGet` and `AttemptStart`/`AttemptAwait`.
- Async `spawn`/function-call handles.
- Resource APIs and sandbox lifecycle.
- Elixir app definition/deploy/runtime support.

### Current limitations

- Only deployed, CBOR-compatible functions can be called.
- No blob inputs/outputs yet, so payloads must fit inline gRPC limits.
- No input-plane optimization yet.
- No retry-policy handling yet.
- No Elixir-native app deploy flow yet.

## gRPC/HTTP client options from Hex

Snapshot from Hex.pm on 2026-06-30.

### Preferred shortlist

| Option | Hex package | Backend | Recent downloads | Fit |
| --- | --- | --- | ---: | --- |
| Official Elixir gRPC | `grpc ~> 1.0` | Gun by default; Mint adapter available | ~640k | Best first choice for full gRPC semantics |
| `conn_grpc` | `conn_grpc ~> 0.4.3` | Wraps/manages gRPC channels | ~37k | Useful for pooling/reconnect on top of gRPC |
| Mint gRPC client | `grpc_client ~> 0.1.3` | Mint | ~900 | Interesting because Mint underlies Finch/Req, but less mature |
| Custom Req/Finch unary gRPC | `req ~> 0.6`, `finch ~> 0.23` | Finch/Mint | Req ~2.2M, Finch ~3.1M | Good for minimal unary + server-streaming prototype, but we own gRPC framing/trailers |
| Erlang gRPC | `egrpc ~> 0.1.1` | Gun | ~60 | Fallback/experimental only |

### Recommendation

Start with **`grpc` using the Mint adapter if possible**, plus **`Req` for blob HTTP**.

Reasoning:

- `grpc` is maintained, high-usage, and supports unary + streaming RPCs.
- It directly understands gRPC semantics instead of making us hand-roll framing.
- It can use `GRPC.Client.Adapters.Mint`; Mint is the same low-level HTTP stack that Finch uses.
- `Req` remains ideal for presigned HTTPS blob transfer.

If we hit channel lifecycle/pooling pain, add `conn_grpc` rather than replacing `grpc`.

If we want lowest dependency/prototype control, build a small Req/Finch gRPC layer for v0 unary calls only, but expect to replace or expand it for streaming and command-router features.

### Notes on Req/Finch for gRPC

`Req` uses `Finch`; `Finch` uses `Mint`. Finch and Req support HTTP/2 streaming and trailers, but neither is a complete gRPC implementation.

A custom Req/Finch gRPC client would need to implement:

- Force HTTP/2 with `connect_options: [protocols: [:http2]]`.
- POST path like `/modal.client.ModalClient/ClientHello`.
- Headers:
  - `content-type: application/grpc`
  - `te: trailers`
  - Modal auth/client metadata.
- gRPC message envelope:
  - 1 byte compression flag.
  - 4 byte big-endian message length.
  - protobuf bytes.
- Decode response frames.
- Read trailers:
  - `grpc-status`
  - `grpc-message`
  - `grpc-status-details-bin` for Modal retry policy.
- Implement server-streaming by parsing multiple gRPC frames from streamed response body.

This is feasible for v0 but not free. For correctness, prefer `grpc`.

---

# v0 — Minimal useful client: call existing Modal Functions

## User-facing promise

An Elixir user can authenticate, look up an already-deployed Modal Function, call it with CBOR-compatible arguments, wait for the result, and receive a decoded Elixir value.

## Complete feature slices

### v0.1 Client bootstrap and health check

API sketch:

```elixir
{:ok, client} = Modal.Client.from_env()
:ok = Modal.Client.hello(client)
```

Build:

- Config loader for env vars and `~/.modal.toml`.
- gRPC channel/client creation.
- Static auth metadata.
- `ClientHello` RPC.
- Basic gRPC error mapping.

Done when:

- We can authenticate against Modal and call `ClientHello`.
- Missing/invalid credentials produce clear errors.

### v0.2 Function lookup

API sketch:

```elixir
{:ok, fun} = Modal.Function.from_name(client, "my-app", "my-function")
```

Build:

- `FunctionGet` RPC.
- Hydrated function handle containing `function_id`, metadata, and client reference.

Done when:

- Existing deployed functions can be found by app/function/environment.

### v0.3 Synchronous function call via control plane

API sketch:

```elixir
{:ok, result} = Modal.Function.remote(fun, [1, 2], %{mode: "fast"})
```

Build:

- CBOR encode `{args, kwargs}` in the Modal-compatible shape.
- `FunctionMap` with one pipelined input.
- Poll `FunctionGetOutputs`.
- Decode CBOR output.
- Surface timeout/internal/remote errors.

Done when:

- Elixir can call a Python-deployed CBOR-compatible Modal function and get a result.

### v0.4 Blob fallback for large inputs/outputs

Build:

- `BlobCreate` / `BlobGet` over gRPC.
- Presigned URL upload/download through `Req`.
- Single-part upload only.

Done when:

- Large function inputs and blob outputs work.

## v0 non-goals

- Deploying Modal apps.
- Python pickle/cloudpickle compatibility.
- Sandboxes.
- Queues/volumes/secrets.
- Multipart blob upload.
- Full input-plane optimization.

---

# v1 — TypeScript-core parity: resources and sandboxes

## User-facing promise

Elixir can use Modal as an external platform client: call/spawn functions, manage common resources, and create/control sandboxes.

## Complete feature slices

### v1.1 Auth-token manager and input-plane function calls

Build:

- `AuthTokenGet`.
- OTP-managed short-lived auth-token cache.
- JWT expiry parsing and refresh window.
- `AttemptStart`, `AttemptAwait`, `AttemptRetry`.

Done when:

- `Modal.Function.remote/3` automatically uses input plane when available.

### v1.2 Async function calls

API sketch:

```elixir
{:ok, call} = Modal.Function.spawn(fun, [1, 2])
{:ok, result} = Modal.FunctionCall.get(call)
```

Done when:

- A function can be spawned and later awaited by function call id.

### v1.3 Core resources

Build complete lookup/create + core ops for:

- Apps.
- Secrets.
- Queues.
- Volumes.

Done when:

- Each resource has a usable end-to-end story.
- Ephemeral resources heartbeat correctly.

### v1.4 Sandbox lifecycle

API sketch:

```elixir
{:ok, image} = Modal.Image.from_registry(client, "python:3.12")
{:ok, sandbox} = Modal.Sandbox.create(client, app, image, command: ["python", "-q"])
{:ok, status} = Modal.Sandbox.poll(sandbox)
:ok = Modal.Sandbox.terminate(sandbox)
```

Done when:

- User can create, inspect, wait for, and terminate a sandbox.

### v1.5 Sandbox exec and streaming via command router

Build:

- `TaskGetCommandRouterAccess` / `SandboxGetCommandRouterAccess`.
- Command-router gRPC client with bearer JWT.
- Exec start/poll/wait.
- Stdout/stderr server-streaming.
- Stdin write.
- JWT refresh on unauthenticated.

Done when:

- User can run commands in a sandbox and stream output.

## v1 non-goals

- Native Elixir app/function deployment.
- Image build DSL.
- Full Python SDK runtime behavior.

---

# v2 — Toward Python SDK equivalence: define, build, deploy, run

## User-facing promise

Elixir users can define Modal apps/functions in Elixir, build/deploy them, and run them on Modal.

## Complete feature slices

### v2.1 Elixir app definition DSL

API sketch:

```elixir
defmodule MyModalApp do
  use Modal.App, name: "my-elixir-app"

  image = Modal.Image.debian_slim() |> Modal.Image.apt_install(["curl"])

  function :add, image: image do
    fn a, b -> a + b end
  end
end
```

Done when:

- Elixir can represent a Modal app graph locally: functions, images, secrets, volumes, metadata.

### v2.2 Image build support

Build:

- Base images.
- apt/run/env/file/mount layers.
- `ImageGetOrCreate` and build log streaming.
- File hashing/upload.

Done when:

- An Elixir-defined image can be built and reused.

### v2.3 Deploy Elixir-defined functions

Build:

- Package Elixir modules/functions into image or mount.
- Define runtime entrypoint for Elixir functions.
- Create Modal Function objects.
- CBOR input/output initially.

Done when:

- An Elixir function can be deployed and invoked remotely from Elixir.

### v2.4 Mix run/deploy loop

API sketch:

```bash
mix modal.run MyModalApp.add -- 1 2
mix modal.deploy MyModalApp
```

Build:

- Mix tasks.
- App heartbeat.
- Log streaming.
- Clean disconnect/stop.

Done when:

- Developer can run and deploy an Elixir Modal app without Python.

### v2.5 Advanced parity

Later additions:

- map/starmap/generators.
- schedules.
- web endpoints for Elixir web stacks.
- multipart blob upload.
- richer image APIs.
- dicts/network file systems/cloud buckets/proxies.
- container runtime APIs.

## v2 non-goals unless explicitly chosen

- Python pickle/cloudpickle compatibility.
- Running arbitrary Python functions from Elixir.
- Perfect Python API naming where idiomatic Elixir differs.
