#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
check() {
    bash scripts/check-portable-rust.sh tests/portable/Cargo.toml portable-smoke "$@"
}
reject() {
    local expected=$1 output
    shift
    if output=$(check "$@" 2>&1) || ! grep -Fq "$expected" <<< "$output"; then
        echo "Expected failure '$expected', got $output" >&2
        exit 1
    fi
}

check std x86_64-unknown-linux-gnu host
arm=thumbv7em-none-eabihf
for target in "$arm" riscv32imac-unknown-none-elf; do
    check core "$target"
    check alloc "$target" heap
done
reject 'target enables std: probe' alloc "$arm" host
reject 'core target enables alloc: probe' core "$arm" heap
reject 'unsupported bare-metal target' core x86_64-unknown-linux-gnu
reject 'no global memory allocator found' alloc "$arm" probe/alloc
