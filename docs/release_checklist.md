# Release Checklist

Use this checklist for every pub.dev release of the
`local_remote_synchronization` ecosystem. **No package is ever published
automatically** — every step below is manual and human-approved.

## 1. Publication order

Releases are staged because adapters depend on a hosted Core version:

1. `local_remote_synchronization` (Core) — **must be published first**.
2. Local adapters: `local_remote_sqflite`, `local_remote_drift`,
   `local_remote_hive`.
3. Remote adapters: `local_remote_rest`, `local_remote_supabase`,
   `local_remote_firestore`, `local_remote_graphql`.

Adapters may be released independently afterwards as long as their
`local_remote_synchronization: ^x.y.z` constraint remains satisfied by a
published Core version. See [publishing.md](publishing.md) for the full
strategy.

## 2. Core version compatibility

- [ ] Core `version` in `pubspec.yaml` is the version being released.
- [ ] Every adapter's Core constraint (`^x.y.z`) accepts the Core version
      being published (`^0.1.0` accepts `0.1.x` only).
- [ ] If Core's public API changed, bump Core **and** review each
      adapter's constraint deliberately — do not silently widen ranges.
- [ ] Each package's `CHANGELOG.md` contains an entry for the exact
      version being published (no invented dates, no claims of a release
      that has not happened).

## 3. Required package metadata (per package)

For each of the eight publishable packages verify `pubspec.yaml`:

- [ ] `name` follows `local_remote_*` convention.
- [ ] `description` is accurate and concise.
- [ ] `version` matches the CHANGELOG entry.
- [ ] `homepage`, `repository`, `issue_tracker` point at the GitHub repo.
- [ ] `environment.sdk` is correct for the package's actual requirements.
- [ ] `environment.flutter` is present **only** for Flutter-dependent
      packages.
- [ ] No `publish_to: none` on publishable packages.
- [ ] No `path:` or `git:` dependencies — all inter-package deps are
      hosted version constraints.

## 4. Package contents

For each publishable package directory verify:

- [ ] `LICENSE` exists and is byte-identical to the repository-root MIT
      license.
- [ ] `README.md` exists, has working install instructions using hosted
      constraints, a minimal usage example, limitations, and a License
      section linking `LICENSE` (relative — must work on pub.dev).
- [ ] `CHANGELOG.md` exists with an entry for the release version.
- [ ] `dart pub publish --dry-run` archive listing contains `lib/`,
      `README.md`, `CHANGELOG.md`, `LICENSE`, `pubspec.yaml` — and no
      `build/`, `.dart_tool/`, `pubspec.lock`, or test-only artifacts
      that should not ship (tests may ship; verify intentionally).

## 5. Workspace resolution

- [ ] `flutter pub get` (or `dart pub get`) at the repository root
      resolves the whole pub workspace cleanly.
- [ ] `melos bootstrap` completes for all workspace members.
- [ ] No `pubspec_overrides.yaml` files are required — the Dart pub
      workspace (`resolution: workspace`) resolves inter-package hosted
      constraints to in-tree packages.
- [ ] `examples/basic_offline_first_app` resolves as a workspace member.

## 6. Code quality gates

Run from the repository root (or via `scripts/check.sh`):

- [ ] `melos format` — `dart format --set-exit-if-changed` clean.
- [ ] `melos analyze` — no analyzer **errors** (lint infos/warnings
      reviewed and accepted).
- [ ] `melos test` — all pure-Dart package tests pass.
- [ ] `melos test:flutter` — all Flutter package tests pass, including
      `examples/basic_offline_first_app`.

## 7. Publish dry-run (every publishable package)

For **each** of the eight packages run:

```bash
cd packages/<package_name>
dart pub publish --dry-run
```

Verify:

- [ ] Archive builds and lists expected files (incl. `LICENSE`).
- [ ] `dart analyze` validation reports no errors.
- [ ] No metadata warnings (missing README/CHANGELOG/license, bad URLs).
- [ ] The only acceptable residual warning before publication is
      "checked-in files are modified in git" — commit first.
- [ ] Distinguish external blockers: a hosted Core constraint that cannot
      resolve externally before Core is published is an **ordering**
      dependency, not an archive-validation failure. Inside the pub
      workspace the constraint resolves locally, so dry-runs validate
      packaging — they do not prove external hosted resolution.

## 8. CI validation

- [ ] `.github/workflows/` CI is green on the release commit: format
      check, analyze, pure-Dart tests, Flutter tests (incl. example app).
- [ ] CI uses a Flutter/Dart SDK compatible with `sdk: ">=3.9.0"`.

## 9. Manual publication (human-operated)

All eight packages release at version `0.1.0`. For each package, **in
the exact order** listed in [publishing.md](publishing.md) (Core first):

1. Ensure a clean git state on the release commit.
2. `cd packages/<package_name>`.
3. `dart pub publish` (interactive — review the archive listing and
   confirm).
4. Verify the package page on pub.dev: README renders, LICENSE detected,
   version matches.
5. Verify hosted resolution from **outside** the workspace (scratch
   project `pub get` — see publishing.md "Post-publish verification").
6. Only then proceed to the next package in the publication order.

**Publishing is not atomic.** If the sequence is interrupted, resume from
the first unpublished package; never republish an already-published
version. See [publishing.md](publishing.md) "Publishing is not atomic"
for partial-release handling.

## 10. Explicit non-automation statement

- [ ] **No package in this repository is published automatically.** CI
      must never run `dart pub publish` (non-dry-run). Publication is a
      deliberate manual step performed by a maintainer per this
      checklist.
