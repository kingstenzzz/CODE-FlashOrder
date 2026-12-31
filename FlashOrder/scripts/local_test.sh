#!/usr/bin/env bash
# Run the shared nine-replica local test with the FlashOrder implementation.
set -euo pipefail
src=$(cd "$(dirname "$0")/.." && pwd)
exec bash "$src/../scripts/protocol_local_test.sh" FlashOrder "${1:-$src/local-test-output}"
