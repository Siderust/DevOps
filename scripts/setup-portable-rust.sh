#!/usr/bin/env bash
set -euo pipefail

case "${1:-}" in
    x86_64-unknown-linux-gnu|thumbv7em-none-eabihf|riscv32imac-unknown-none-elf|riscv32imc-unknown-none-elf)
        rustup toolchain install 1.99.0 --profile minimal --target "$1"
        ;;
    xtensa-esp32-none-elf)
        tmp=$(mktemp -d)
        trap 'rm -rf "$tmp"' EXIT
        curl -fsSL https://github.com/esp-rs/espup/releases/download/v0.19.0/espup-x86_64-unknown-linux-gnu -o "$tmp/espup"
        echo "f31411c64dffff4da0f0e23c432b9a5fda48942ff8695b8b21009ceb7007bcc0  $tmp/espup" | sha256sum -c -
        chmod +x "$tmp/espup"
        "$tmp/espup" install --targets esp32 --toolchain-version 1.97.0.0 \
            --crosstool-toolchain-version 16.1.0_20260609 --export-file "$HOME/export-esp.sh"
        ;;
    *) echo "Unsupported Rust target: ${1:-}" >&2; exit 2 ;;
esac
