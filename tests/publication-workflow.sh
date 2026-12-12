#!/usr/bin/env bash
# Exercise the exact reusable workflow shell steps without a registry credential.
set -euo pipefail

workflow=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/.github/workflows/publish-cargo.yml
scratch=$(mktemp -d)
trap 'rm -rf -- "$scratch"' EXIT

extract_step() {
    awk -v step="$1" '
        $0 == "        name: " step || $0 == "      - name: " step { selected=1 }
        selected && /^        run:.*\|$/ { shell=1; next }
        shell && /^          / { print substr($0, 11); next }
        shell && /^$/ { print; next }
        shell { exit }
    ' "$workflow" > "$scratch/$2"
    test -s "$scratch/$2"
}

reject() {
    local expected=$1
    shift
    if "$@" >"$scratch/rejected" 2>&1; then
        printf 'Unexpected acceptance: %s\n' "$*" >&2
        exit 1
    fi
    grep -F "$expected" "$scratch/rejected" >/dev/null
}

extract_step 'Authorize tagged checkout' authorize.sh
extract_step 'Match the verified release' match.sh
extract_step 'Verify release packages' publish.sh

git init --quiet --initial-branch=main "$scratch/consumer"
cd "$scratch/consumer"
git config user.name Fixture
git config user.email fixture@example.invalid
git config commit.gpgsign false
git config tag.gpgsign false
git commit --quiet --allow-empty -m 'feat: released fixture'
original=$(git rev-parse HEAD)
git tag -a v1.2.3 -m 'Fixture release'
git commit --quiet --allow-empty -m 'fix: advance the release branch'
latest=$(git rev-parse HEAD)
git update-ref refs/remotes/origin/main "$latest"

export RELEASE_BRANCH=main RELEASE_TAG=v1.2.3 RUSTUP_TOOLCHAIN=1.99.0
export PUBLICATION_ENVIRONMENT=crates-io ALLOWED_PACKAGES='example-macros example-core example'
export GITHUB_OUTPUT="$scratch/authorized"
export EXPECTED_RELEASE_COMMIT='' PENDING_PACKAGES=''
export GITHUB_EVENT_NAME=push GITHUB_REF=refs/tags/v1.2.3 GITHUB_SHA="$original"
bash "$scratch/authorize.sh"
test "$(git rev-parse HEAD)" = "$original"
printf 'commit=%s\npackages=example-macros example-core example\n' "$original" | diff -u "$GITHUB_OUTPUT" -
GITHUB_SHA=$(git rev-parse refs/tags/v1.2.3) bash "$scratch/authorize.sh"
GITHUB_SHA="$latest" reject 'match the triggering' bash "$scratch/authorize.sh"
GITHUB_REF=refs/heads/main reject 'match the triggering' bash "$scratch/authorize.sh"
ALLOWED_PACKAGES='example example' reject 'Duplicate package in allowlist' bash "$scratch/authorize.sh"
GITHUB_EVENT_NAME=pull_request reject 'requires a tag push' bash "$scratch/authorize.sh"
PENDING_PACKAGES=example reject 'Recovery inputs require a manual run' bash "$scratch/authorize.sh"
RELEASE_BRANCH=other reject 'must be reachable' bash "$scratch/authorize.sh"

export GITHUB_EVENT_NAME=workflow_dispatch GITHUB_REF=refs/heads/main GITHUB_SHA="$latest"
export EXPECTED_RELEASE_COMMIT="$original" PENDING_PACKAGES='example example-core'
git checkout --quiet --detach "$latest"
: > "$GITHUB_OUTPUT"
bash "$scratch/authorize.sh"
test "$(git rev-parse HEAD)" = "$original"
printf 'commit=%s\npackages=example example-core\n' "$original" | diff -u "$GITHUB_OUTPUT" -
EXPECTED_RELEASE_COMMIT="$latest" reject 'must match the release tag' bash "$scratch/authorize.sh"
GITHUB_REF=refs/heads/feature reject 'Dispatch recovery from main' bash "$scratch/authorize.sh"
PENDING_PACKAGES='example example' reject 'Duplicate package in recovery selection' bash "$scratch/authorize.sh"
PENDING_PACKAGES='example-ffi' reject 'cannot publish example-ffi' bash "$scratch/authorize.sh"
PENDING_PACKAGES='' reject 'Supply space-separated' bash "$scratch/authorize.sh"
PENDING_PACKAGES=$'example\nexample-core' reject 'Supply space-separated' bash "$scratch/authorize.sh"

export VERIFIED_COMMIT="$original" VERIFIED_PACKAGES='example example-core'
export AUTHORIZED_COMMIT="$original" AUTHORIZED_PACKAGES="$VERIFIED_PACKAGES"
bash "$scratch/match.sh"
VERIFIED_COMMIT='' reject 'same commit and packages' bash "$scratch/match.sh"
VERIFIED_PACKAGES='' reject 'same commit and packages' bash "$scratch/match.sh"
AUTHORIZED_COMMIT="$latest" reject 'same commit and packages' bash "$scratch/match.sh"
AUTHORIZED_PACKAGES=example reject 'same commit and packages' bash "$scratch/match.sh"

mkdir -p .github/devops/scripts
cat > .github/devops/scripts/publish-cargo.sh <<'MOCK'
#!/usr/bin/env bash
set -euo pipefail
printf '%s\n' "$@" > "$CARGO_CALL"
if [[ "${*: -1}" == --dry-run ]]; then
    [[ -z "${CARGO_REGISTRY_TOKEN:-}" ]]
else
    [[ "${CARGO_REGISTRY_TOKEN:-}" == fixture-upload-token ]]
fi
MOCK
export CARGO_CALL="$scratch/cargo-call" PACKAGES="$VERIFIED_PACKAGES"
expected=(v1.2.3 refs/remotes/origin/main --package example --package example-core)
env -u CARGO_REGISTRY_TOKEN MODE=dry-run bash "$scratch/publish.sh"
printf '%s\n' "${expected[@]}" --dry-run | diff -u "$CARGO_CALL" -
MODE=publish CARGO_REGISTRY_TOKEN='' reject 'Configure CRATES_IO_TOKEN' bash "$scratch/publish.sh"
MODE=publish CARGO_REGISTRY_TOKEN=environment-only reject 'Configure CRATES_IO_TOKEN' bash "$scratch/publish.sh"
MODE=publish CARGO_REGISTRY_TOKEN=fixture-upload-token bash "$scratch/publish.sh"
printf '%s\n' "${expected[@]}" | diff -u "$CARGO_CALL" -
