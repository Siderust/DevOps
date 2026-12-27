#!/usr/bin/env bash
set -euo pipefail

fail() { echo "portable-rust: $*" >&2; exit 1; }
if (( $# < 4 || $# > 5 )); then
    echo "Usage: $0 MANIFEST BIN std|alloc|core TARGET [FEATURES]" >&2
    exit 2
fi
manifest=$1
bin=$2
profile=$3
target=$4
features=${5:-}
toolchain=1.99.0
build=()
link=()
case "$profile/$target" in
    std/x86_64-unknown-linux-gnu) ;;
    alloc/*|core/*)
        case "$target" in
            thumbv7em-none-eabihf|riscv32imac-unknown-none-elf|riscv32imc-unknown-none-elf) ;;
            xtensa-esp32-none-elf)
                toolchain=esp
                [[ $(rustc +esp -V) == *'(1.97.0.0)' ]] || fail "expected Espressif Rust 1.97.0.0"
                build=(-Zbuild-std=core)
                if [[ $profile == alloc ]]; then build=(-Zbuild-std=core,alloc); fi
                link=(-- -C link-arg=-nostartfiles -C link-arg=-Wl,-e,_start)
                ;;
            *) fail "unsupported bare-metal target $target" ;;
        esac ;;
    *) fail "unsupported profile/target $profile/$target" ;;
esac

echo "Checking $manifest ($bin, $profile, $target, features=$features)"
rustc "+$toolchain" -Vv
args=(--locked --manifest-path "$manifest" --target "$target" --no-default-features)
if [[ -n $features ]]; then args+=(--features "$features"); fi

# Use identical feature selection for both commands. Exclude host and dev edges
# but retain the unified feature set of every normal transitive dependency.
graph=$(cargo "+$toolchain" tree "${args[@]}" -e normal,no-proc-macro --prefix none --format '{p}|{f}')
echo "$graph"
if [[ $profile != std ]]; then
    while IFS= read -r line; do
        enabled=,${line##*|},
        [[ $enabled != *,std,* ]] || fail "target enables std: $line"
        if [[ $profile == core && $enabled == *,alloc,* ]]; then
            fail "core target enables alloc: $line"
        fi
    done <<< "$graph"
fi

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cargo "+$toolchain" rustc "${args[@]}" "${build[@]}" --release --bin "$bin" \
    --message-format=json-render-diagnostics "${link[@]}" > "$tmp/build.jsonl"
exe=$(jq -er 'select(.reason == "compiler-artifact" and .executable != null and
    (.target.kind | index("bin"))) | .executable' "$tmp/build.jsonl")
[[ -x $exe ]] || fail "expected one linked executable for $bin"
if [[ $profile == std ]]; then
    "$exe"
    echo "Ran $exe"
else
    readelf -Ws "$exe" > "$tmp/symbols"
    grep -Eq 'FUNC +GLOBAL +DEFAULT +[0-9]+ +_start$' "$tmp/symbols" ||
        fail "missing _start in $exe (keep symbols and the smoke workload)"
    if [[ $profile == core ]] && grep -Eq '__rust_(alloc|dealloc|realloc)$' "$tmp/symbols"; then
        fail "allocator symbols in core executable"
    fi
    size "$exe"
    echo "Linked $exe (no device execution)"
fi
