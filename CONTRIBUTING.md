# Contributing to DevOps

Open a pull request with an English [Conventional Commit](https://www.conventionalcommits.org/en/v1.0.0/) title and use the same convention for commits. Document consumer-facing changes and run `bash tests/release.sh` with the prerequisites in the [README](README.md). DevOps tests its own scripts directly with disposable consumer repositories.

To prepare a DevOps release, fetch the complete history and tags, start from a clean branch based on `main`, and run the pinned Commitizen installation.

```sh
export TZ=UTC
cz bump --yes --dry-run --check-consistency
cz bump --yes --check-consistency
```

For the first release, Commitizen can bump from the version in `.cz.toml` before any release tag exists. Open a release PR containing the generated commit. After review and merge, an authorized maintainer can push the matching tag after confirming the tagged commit is reachable from `main`. Keep release tags immutable. A review branch can be pinned by early adopters as an explicit pre-release integration.

## Maintain the Commitizen lock

Resolve the intended Commitizen version and all transitive dependencies in a fresh CPython 3.12 environment. Use the public PyPI index and wheels only.

```sh
scratch=$(mktemp -d)
python3 -m venv "$scratch/resolve"
PIP_CONFIG_FILE=/dev/null "$scratch/resolve/bin/pip" --isolated install \
  --index-url https://pypi.org/simple --only-binary=:all: 'commitizen==4.20.1'
"$scratch/resolve/bin/pip" check
"$scratch/resolve/bin/pip" freeze
```

Update every exact pin in `requirements-commitizen.txt`. For each pinned version, consult the PyPI release metadata and record the SHA-256 digests of the supported universal wheels and CPython 3.12 manylinux wheels for x86-64 and arm64. For example:

```sh
curl -fsSL https://pypi.org/pypi/commitizen/4.20.1/json |
  jq -r '.urls[] | select(.yanked == false) | [.filename, .digests.sha256] | @tsv'
```

Review wheel provenance and dependency changes, append each permitted digest as `--hash=sha256:...`, then run `bash tests/install.sh` and the release suite with the locked installer. The installer uses hash checking and excludes source builds. The composite action pins the runtime patch and setup action by SHA. When changing the runtime, verify wheel availability for both documented architectures.

See the [shared governance policy](docs/governance.md) for commit and PR requirements, local hooks, release PRs, and integration. Repository administrators should use the [activation guide](docs/governance-protection.md).
