# Contributing to DevOps

Open a pull request with an English [Conventional Commit](https://www.conventionalcommits.org/en/v1.0.0/) title and use the same convention for commits. Document consumer-facing changes and run `bash tests/release.sh` with the prerequisites in the [README](README.md). DevOps tests its own scripts directly with disposable consumer repositories.

To prepare a DevOps release, fetch the complete history and tags, start from a clean branch based on `main`, and run the pinned Commitizen installation.

```sh
export TZ=UTC
cz bump --dry-run --check-consistency
cz bump --yes --check-consistency
```

For the first release, Commitizen can bump from the version in `.cz.toml` before any release tag exists. Open a release PR containing the generated commit. After review and merge, an authorized maintainer can push the matching tag after confirming the tagged commit is reachable from `main`. Keep release tags immutable. A review branch can be pinned by early adopters as an explicit pre-release integration.
