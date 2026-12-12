#!/usr/bin/env bash
# Exercise clean reinstalls and pip's integrity validation.
set -euo pipefail
devops=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
scratch=$(mktemp -d)
trap 'rm -rf -- "$scratch"' EXIT

env_path="$scratch/managed"
bin=$(bash "$devops/scripts/install-commitizen.sh" "$env_path")
"$bin/python" -m pip freeze > "$scratch/first"
touch "$env_path"/lib/python3.12/site-packages/undeclared_module.py
test "$(bash "$devops/scripts/install-commitizen.sh" "$env_path")" = "$bin"
test ! -e "$env_path"/lib/python3.12/site-packages/undeclared_module.py
"$bin/python" -m pip freeze | diff -u "$scratch/first" -
"$bin/python" -m pip check

mkdir -p "$scratch/untouched" "$scratch/tampered/scripts"
touch "$scratch/untouched/sentinel"
if bash "$devops/scripts/install-commitizen.sh" "$scratch/untouched"; then
    echo "Expected refusal to overwrite an unmanaged directory." >&2
    exit 1
fi
test -f "$scratch/untouched/sentinel"

cp "$devops/scripts/install-commitizen.sh" "$scratch/tampered/scripts/"
sed '/^commitizen==/{n;s/sha256:.*/sha256:0000000000000000000000000000000000000000000000000000000000000000/;}' \
    "$devops/requirements-commitizen.txt" > "$scratch/tampered/requirements-commitizen.txt"
if bash "$scratch/tampered/scripts/install-commitizen.sh" "$scratch/wrong-hash" > "$scratch/pip.log" 2>&1; then
    echo "Expected pip to reject the tampered package hash." >&2
    exit 1
fi
grep -i 'do not match the hashes' "$scratch/pip.log"
