#!/usr/bin/env bash
set -euo pipefail

root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
scratch=$(mktemp -d)
trap 'rm -rf -- "$scratch"' EXIT
export FIXTURE="$scratch" GITHUB_REPOSITORY=Siderust/example GITHUB_EVENT_NAME=workflow_dispatch
export RELEASE_INDEX_ATTEMPTS=2 RELEASE_INDEX_INTERVAL=0
mkdir "$scratch/bin"
export PATH="$scratch/bin:$PATH"

cat > "$scratch/bin/gh" <<'MOCK'
#!/usr/bin/env bash
set -euo pipefail
case "$1 $2" in
    'api --paginate') cat "$FIXTURE/releases" ;;
    'api --method'|'release create')
        printf '%s\n' "$@" > "$FIXTURE/writes"
        while (( $# )); do
            case "$1" in
                --notes-file) cp "$2" "$FIXTURE/notes" ;;
                body=@*) cp "${1#body=@}" "$FIXTURE/notes" ;;
            esac
            shift
        done
        ;;
    *) exit 1 ;;
esac
MOCK
cat > "$scratch/bin/curl" <<'MOCK'
#!/usr/bin/env bash
set -euo pipefail
if [[ "${*: -1}" == https://pypi.org/* ]]; then
    cat "$FIXTURE/pypi"
    exit
fi
crate=${*: -1}
crate=${crate##*/}
cat "$FIXTURE/$crate"
MOCK
chmod +x "$scratch/bin/"{gh,curl}

git init --quiet --initial-branch=main "$scratch/repo"
cd "$scratch/repo"
git config user.name Fixture
git config user.email fixture@example.invalid
git config commit.gpgsign false
git config tag.gpgsign false
cat > CHANGELOG.md <<'NOTES'
## [1.2.3] - 2026-01-01
### Fixed
- Notes for this release.
## [1.2.2]
- Earlier notes.
NOTES
git add CHANGELOG.md
git commit -qm 'fix: release fixture'
commit=$(git rev-parse HEAD)
git tag -a v1.2.3 -m Fixture
git update-ref refs/remotes/origin/main "$commit"
git clone -q --bare . "$scratch/origin"
git remote add origin "$scratch/origin"

finalize() {
    bash "$root/scripts/publish-github-release.sh" "$@"
}
reject() {
    local expected=$1
    shift
    if finalize "$@" > "$scratch/failure" 2>&1; then
        echo 'Unexpected release creation' >&2
        exit 1
    fi
    grep -F "$expected" "$scratch/failure"
}
printf '[[]]\n' > "$scratch/releases"
printf '{"vers":"1.2.3","yanked":false}\n' > "$scratch/example-core"
printf '{"vers":"1.2.3","yanked":true}\n' > "$scratch/example"
reject 'does not match' v1.2.3 "$(git rev-parse 'v1.2.3^{tag}')" 'example-core example'
reject 'Missing release tag' v1.2.4 "$commit" 'example-core example'
reject 'missing or yanked for: example' v1.2.3 "$commit" 'example-core example'
printf '{"info":{"version":"1.2.3"},"urls":[{"yanked":true}]}\n' > "$scratch/pypi"
reject 'PyPI:example' v1.2.3 "$commit" '' example
test ! -e "$scratch/writes"
printf '{"info":{"version":"1.2.3"},"urls":[{"yanked":false}]}\n' > "$scratch/pypi"
finalize v1.2.3 "$commit" '' example
printf '{"vers":"1.2.3","yanked":false}\n' > "$scratch/example"
finalize v1.2.3 "$commit" 'example-core example'
grep -Fx -- --verify-tag "$scratch/writes"
grep -Fx -- --latest=false "$scratch/writes"
printf '### Fixed\n- Notes for this release.\n' | diff -u "$scratch/notes" -

printf '[[{"id":42,"draft":true,"tag_name":"v1.2.3"}]]\n' > "$scratch/releases"
finalize v1.2.3 "$commit" 'example-core example'
grep -Fx 'repos/Siderust/example/releases/42' "$scratch/writes"
grep -Fx 'draft=false' "$scratch/writes"

printf '[[{"id":42,"draft":false,"tag_name":"v1.2.3"}]]\n' > "$scratch/releases"
: > "$scratch/writes"
finalize v1.2.3 "$commit" 'example-core example'
test ! -s "$scratch/writes"
git tag v1.2.5 "$commit"
reject 'exactly one changelog section for 1.2.5' v1.2.5 "$commit" 'example-core example'
