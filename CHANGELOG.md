# Changelog

DevOps uses Commitizen to generate release entries from Conventional Commits.

## [0.3.0] - 2027-01-01
### BREAKING CHANGE
- Consumers must grant statuses read to the reusable caller,
configure the status App bot account ID and supply the reviewed snapshot
digest in manual integration requests.

### Feat
- **ci**: check portable Rust consumers on host and bare-metal targets (#25)
- **ci**: check portable Rust consumers on host and bare-metal targets

### Fix
- **governance**: bind trusted status to the PR lifecycle (#26)
- **governance**: bind trusted status to the PR lifecycle
- **release**: preserve the Unreleased heading during Commitizen replay (#24)
- **release**: preserve the Unreleased heading during Commitizen replay

## [0.2.0] - 2026-12-13
### Feat
- **governance**: plan and provision enrolled repositories (#17)
- **governance**: plan and provision enrolled repositories
- **governance**: inventory repositories and audit onboarding readiness (#15)
- **governance**: inventory repositories and audit onboarding readiness

### Fix
- **governance**: skip deployments for status jobs (#20)
- **governance**: skip deployments for status jobs
- **governance**: pass protected App secrets by name (#19)
- **governance**: pass protected App secrets by name
- **governance**: request team repository permission metadata
- **governance**: authenticate App coverage reads with bearer JWTs
- **governance**: fail closed on incomplete administrative audits

## [0.1.6] - 2026-12-13
### Fix
- **governance**: manage scoped GitHub Actions event policies
- **governance**: manage scoped GitHub Actions event policies

## [0.1.5] - 2026-12-12
### Fix
- **release**: preserve the configured changelog source
- **release**: preserve the configured changelog source

## [0.1.4] - 2026-12-12
### Fix
- **release**: replay tags that predate the changelog
- **release**: support a separate changelog for untagged history
- **ci**: share JavaScript binding setup
- **governance**: support adopted release history and isolate commit audits
- **release**: replay tags that predate the changelog

## [0.1.3] - 2026-12-12
### Fix
- **release**: share binding publication and metadata helpers
- **release**: support the canonical first-release preamble
- **release**: verify PyPI availability before finalizing GitHub
- **release**: share binding publication and metadata helpers

## [0.1.2] - 2026-12-12
### Fix
- **release**: automate GitHub releases and manual FFI checks
- **release**: automate GitHub releases and manual FFI checks

## [0.1.1] - 2026-12-12
### Fix
- **release**: read the pre-bump version during adoption (#3)
- **release**: read the pre-bump version during adoption
- **governance**: replay Cargo releases during adoption (#2)
- **governance**: replay Cargo releases during adoption

## [0.1.0] - 2026-12-12
### Feat
- **governance**: add trusted PR validation and controlled merges
- **release**: centralize Rust release tooling

### Fix
- **governance**: support release replay during initial adoption
- **governance**: verify the controlled merge ruleset contract
- **governance**: validate bootstrap and consistent consumer pins
- **release**: harden publication and verify first releases
- **release**: support first adoption and pin the runner image

### Refactor
- **governance**: decouple validation from community templates
- **release**: centralize Cargo publication workflows
