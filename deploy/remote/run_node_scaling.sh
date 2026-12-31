#!/usr/bin/env bash
# Backward-compatible entry point for the repository's node scaling benchmark.
set -euo pipefail
script_dir=$(cd "$(dirname "$0")" && pwd)
exec "$script_dir/remote-test.sh" "$@"
