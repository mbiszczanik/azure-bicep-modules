# Changelog

All notable changes to this repository are documented here. The format is based
on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and the project
aims to follow semantic versioning per module.

## [Unreleased]

### Changed

- `ptn/secure-hub-spoke-avnm`: `deleteExistingPeering` now defaults to `false`, so
  applying the connectivity configuration keeps existing classic hub-spoke peerings.
  Set it to `true` to delete them. This is a breaking change for callers that relied
  on the old default; the module version is now 0.2.0.
- Quality CI: the PSRule job installs pinned PSRule 2.9.0 and PSRule.Rules.Azure
  1.47.0 instead of the latest PSRule.Rules.Azure.
- Repository tooling: `mise.toml` pins the Bicep CLI (0.49.2) and defines `check` and `check:fast`; the CI Bicep job runs `mise run check` through `tools/check-bicep.sh` instead of installing the latest CLI. Added `AGENTS.md`.
- `ptn/secure-hub-spoke-avnm` README: refreshed the AVM baseline to September
  2026. `avm/ptn/network/hub-networking` is no longer orphaned; the remaining
  gaps were re-verified against its 0.5.0 release. Added a "Dependency risk"
  section recording that `avm/res/network/network-manager` is now orphaned and
  what triggers a re-check. The root README no longer calls hub-networking
  orphaned.

## [0.1.0] - 2026-06-16

### Added

- Repository scaffolding: README with AVM-first positioning and a "when to use
  this vs raw AVM" decision guide, MIT license, strict `bicepconfig.json`,
  `.gitignore`, and design principles documentation.
- Quality CI (`quality.yml`): Bicep build and lint, PSRule for Azure static
  analysis, and markdownlint. Azure DevOps parity pipeline as a reference.
- `ptn/secure-hub-spoke-avnm` pattern module, fully built: hub and spoke virtual
  networks connected with an Azure Virtual Network Manager connectivity
  configuration, an enforced security admin baseline, organizational-default
  network security groups (including outbound lateral-traversal denies), and
  diagnostics. Includes `basic`, `waf-aligned`, and `multi-env` examples and a
  reference deployment test.
- Scaffolds (README, `version.json`, and `// TODO(author):`) for
  `ptn/monitoring-baseline`, `res/key-vault`, `utl/naming`, and `utl/tagging`.
