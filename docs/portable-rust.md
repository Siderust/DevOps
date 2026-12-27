# Portable Rust checks

Use one job per supported consumer and feature set. Start with a standalone
binary package, its own `[workspace]` (resolver 2 or later) and a committed
Cargo.lock. Include the libraries under test as normal dependencies. Disable
their defaults where appropriate and forward the package's own feature names.
Combine dependencies in the same binary to exercise feature unification.

After checkout with submodules enabled, use the reviewed DevOps gitlink on
an ephemeral Ubuntu 24.04 x86-64 runner with rustup, jq and GNU binutils:

```yaml
- uses: ./.github/devops/actions/portable-rust
  with:
    manifest: ci/smoke/Cargo.toml
    bin: smoke
    profile: core
    target: thumbv7em-none-eabihf
    features: geometry,time
```

The action installs the toolchain. Cargo runs with `--locked`,
`--no-default-features` and the optional comma-separated consumer features.
For a default-enabled dependency, select its defaults in the consumer manifest.
Only schedule combinations the library claims to support. Run untrusted PR
code with read-only permissions and no secrets.

| Tier | Target | Compiler | Evidence |
| --- | --- | --- | --- |
| PR | x86_64-unknown-linux-gnu | Rust 1.99.0 | std binary runs and must exit successfully |
| PR | thumbv7em-none-eabihf (Cortex-M4F class) | Rust 1.99.0 | core and alloc link |
| PR | riscv32imac-unknown-none-elf | Rust 1.99.0 | core and alloc link |
| Manual | riscv32imc-unknown-none-elf (ESP32-C3 class) | Rust 1.99.0 | core and alloc link |
| Manual | xtensa-esp32-none-elf (ESP32) | Espressif Rust 1.97.0.0, GCC 16.1.0_20260609 via espup 0.19.0 | core and alloc link using build-std |

## Consumer contract

Use a normal main with assertions for std. For both bare-metal profiles use
`#![no_std]`, `#![no_main]`, panic abort, a panic handler and an exported
unstripped `_start` function. Call the workload with observable inputs and
outputs. Xtensa uses GCC without startup files. See the [fixture](../tests/portable)
for a minimal example. The alloc workload boxes one value using a single-use
allocator. The core workload defines no allocator. Keep allocator providers
out of all core dependencies.

The log prints the resolved target graph and enabled features. Build and
procedural macro edges are excluded. The fixture uses the same dependency
with std on the build host and without it on the device. Any literal `std`
feature on the bare-metal graph fails, as does `alloc` for core. Review custom
feature names separately. Linking catches missing allocator and OS dependencies
in the exercised binary. The core symbol check also rejects retained Rust
allocation entry points. Symbol checks cannot rule out inlined allocators,
unused code or custom memory pools.

## Reproduce from DevOps

```bash
bash scripts/setup-portable-rust.sh thumbv7em-none-eabihf
bash scripts/setup-portable-rust.sh riscv32imac-unknown-none-elf
bash tests/portable.sh
```

For the dedicated [ESP32 workflow](../.github/workflows/portable-qualification.yml)
select **ESP32 link qualification** in Actions and dispatch the desired revision,
or run the following in a fresh environment. The Xtensa installer writes
`~/export-esp.sh` and installs the rustup toolchain named `esp`.

```bash
set -e
for target in riscv32imc-unknown-none-elf xtensa-esp32-none-elf; do
  bash scripts/setup-portable-rust.sh "$target"
  if [[ $target == xtensa-* ]]; then source ~/export-esp.sh; fi
  bash scripts/check-portable-rust.sh tests/portable/Cargo.toml portable-smoke core "$target"
  bash scripts/check-portable-rust.sh tests/portable/Cargo.toml portable-smoke alloc "$target" heap
done
```

Preserve the run URL, consumer and DevOps revisions, lockfile, compiler output,
features, target graph and link results for each candidate. DevOps CI covers
only its fixture. Each adopting repository needs its own workload and evidence.
These bare-metal binaries lack board startup and memory maps. Do not flash them.
Section sizes are diagnostic. Device execution, scientific equivalence, peak
memory and timing need separate qualification on the intended hardware.
