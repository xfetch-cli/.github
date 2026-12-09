# Changelog

## 2026-12-09

- Added a reusable native artifact workflow (`.github/workflows/native-artifacts.yml`)
  and `scripts/native-artifacts.sh` with `plan`, `release`, `build` and
  `finalize` actions. It discovers `xfetch-artifacts.json` sidecars and builds
  each native addon on Linux x86_64/aarch64, macOS x86_64/aarch64 and Windows
  x86_64, publishing one `native-<name>-v<version>` release per addon.
- Sidecar updates target `main` through a bot pull request
  (`native-artifacts/sidecars`) because `main` is protected; `dev` keeps the
  direct push used during validation. The bot commit keeps the
  `[native-artifacts]` marker so caller workflows skip the follow-up push.
- Added a `tooling_ref` input so the workflow can be tested against a tooling
  branch before the script reaches `main`; callers default to `main`.
- Normalized `sha256sum` output on Windows/Git Bash (a leading `\` was being
  embedded in sidecar digests) and made `finalize` reject digests that are not
  64 lowercase hex characters.

## 2026-12-03

- Expanded `.gitignore` and documented the dev-branch PR workflow.
