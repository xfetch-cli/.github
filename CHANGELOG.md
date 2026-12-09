# Changelog

## 2026-12-09

- Native artifact workflows now live in each addon repository (`plugins`,
  `effects`, `extensions`) with their own copy of
  `scripts/native-artifacts.sh`. Each repository builds and publishes
  independently, so a failure in one cannot block the other two.
- Removed the temporary reusable `native-artifacts.yml` and its shared script
  from this repository. `.github` keeps the shared wasm workflow only.
- Refreshed the organization profile with the full public repository list
  (`commands`, `context`, and `.github` included) and linked the
  [xfetch-layers](https://github.com/xfetch-layers) organization and its
  routing catalog.

## 2026-12-03

- Expanded `.gitignore` and documented the dev-branch PR workflow.
