# Changelog

DevOps uses Commitizen to generate release entries from Conventional Commits.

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
