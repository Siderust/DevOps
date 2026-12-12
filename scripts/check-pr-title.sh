#!/usr/bin/env bash
set -euo pipefail
if (( $# != 1 )); then
    echo "Usage: $0 TITLE" >&2
    exit 2
fi
cd "$(git rev-parse --show-toplevel)"
cz check --message "$1"
