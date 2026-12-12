#!/usr/bin/env bash
# Commitizen pre-bump hook. Manifest arguments are relative to the repo root.
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"

cargo update --workspace
git add -- Cargo.toml Cargo.lock
for manifest in "$@"; do
    lockfile="$(dirname "$manifest")/Cargo.lock"
    git ls-files --error-unmatch -- "$lockfile" >/dev/null
    cargo update --workspace --manifest-path "$manifest"
    git add -- "$lockfile"
done
