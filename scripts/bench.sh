#!/usr/bin/env bash
# Prints the provider's timings.
#
#   DRYAD=/path/to/dryad scripts/bench.sh --micro      hot paths, no server
#   PGTEST_URL=postgres://user@127.0.0.1:5432/db PGPASSWORD=... \
#   DRYAD=/path/to/dryad scripts/bench.sh              against a live server
#
# Extra arguments go to dryad (e.g. --vm).
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
script="$root/bench/bench.dryad"
if [[ "${1:-}" == "--micro" ]]; then
    script="$root/bench/micro.dryad"
    shift
else
    : "${PGTEST_URL:?set PGTEST_URL, or pass --micro}"
fi
exec "${DRYAD:-dryad}" --allow-net "$@" "$script"
