#!/usr/bin/env bash
set -euo pipefail

tools=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
scratch=$(mktemp -d)
trap 'rm -rf -- "$scratch"' EXIT
cd "$scratch"
git init -q
git config user.name Fixture
git config user.email fixture@example.invalid
git config commit.gpgsign false
mkdir scripts
printf '{"changelog":"RELEASES.md"}\n' > scripts/release-sync.json
cp "$tools/templates/changelog-preamble.md" RELEASES.md
printf '# History\n\n## [0.1.0]\n\n- Historical npm notes.\n' > CHANGELOG.md
git add .
git commit -qm 'docs: preserve legacy notes'
printf '## [1.0.1] - 2026-01-01\n\n- New release.\n' > RELEASES.md
CZ_PRE_CURRENT_VERSION=1.0.0 CZ_PRE_NEW_VERSION=1.0.1 python3 "$tools/scripts/sync-release-metadata.py"
head -c "$(wc -c < "$tools/templates/changelog-preamble.md")" RELEASES.md |
    cmp "$tools/templates/changelog-preamble.md" -
grep -Fx -- '- New release.' RELEASES.md
git diff --exit-code HEAD -- CHANGELOG.md
