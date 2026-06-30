#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
protoc --elixir_out=plugins=grpc:./lib -I.. ../modal_proto/api.proto
