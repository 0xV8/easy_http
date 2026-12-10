#!/bin/bash
# Runs the servers in a separate process, then the benchmark.
# Usage: bench/run_easy.sh [RESULTS_JSON]   (default: bench/results.json, git-ignored)
set -u
DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(dirname "$DIR")"
INFO="$(mktemp)"
rm -f "$INFO"
ruby "$DIR/easy_server.rb" "$INFO" &
SERVER=$!
trap 'kill $SERVER 2>/dev/null' EXIT
for _ in $(seq 50); do [ -s "$INFO" ] && break; sleep 0.2; done
ruby -I"$ROOT/lib" "$DIR/easy_bench.rb" "$INFO" "${1:-$DIR/results.json}"
