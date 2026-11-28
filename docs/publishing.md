# Publishing Strategy

This document records the pub.dev publication strategy for the
`local_remote_synchronization` ecosystem.

## Decision

All eight packages under `packages/` are intended for pub.dev publication:

| Package | Kind | pub.dev name |
|---|---|---|
| `local_remote_synchronization` | Core (pure Dart) | `local_remote_synchronization` |
| `local_remote_sqflite` | Local adapter (Flutter) | `local_remote_sqflite` |
| `local_remote_drift` | Local adapter (pure Dart) | `local_remote_drift` |
| `local_remote_hive` | Local adapter (pure Dart) | `local_remote_hive` |
| `local_remote_rest` | Remote adapter (Flutter) | `local_remote_rest` |
| `local_remote_supabase` | Remote adapter (Flutter) | `local_remote_supabase` |
| `local_remote_firestore` | Remote adapter (Flutter) | `local_remote_firestore` |
| `local_remote_graphql` | Remote adapter (pure Dart) | `local_remote_graphql` |

**Not published:**

- `examples/basic_offline_first_app` — reference application, keeps
  `publish_to: none` (its hosted `^0.1.0` constraints resolve in-workspace).
- The workspace root — `publish_to: none`.

### Rationale

- Every package is independently consumable: adapters depend only on the
  Core contracts (`RemoteSyncAdapter`, `LocalStorageAdapter`, models),
  never on each other or on local storage implementations.
- Package names already follow pub.dev conventions and are unique enough
  to avoid collisions.
- All packages carry complete metadata (description, homepage,
  repository, issue tracker, MIT LICENSE, README, CHANGELOG).

## Dependency strategy

- Adapter `pubspec.yaml` files declare a **hosted** constraint on the
  Core: `local_remote_synchronization: ^0.1.0`.
- No publishable package retains a `path:` or `git:` dependency.
- Local monorepo development is unaffected: all workspace members declare
  `resolution: workspace` and are listed in the root pub workspace, so the
  Dart pub workspace resolver maps the hosted `^0.1.0` constraint to the
  in-tree Core package automatically. No `pubspec_overrides.yaml` files
  or Melos `usePubspecOverrides` setting are required or generated.

## Release order

Because adapter packages depend on a hosted Core version, releases are
staged. **All eight packages release at version `0.1.0`.** Publish in
exactly this order:

1. `local_remote_synchronization` — Core; **must be published first**.
2. `local_remote_sqflite` — local adapter (Flutter).
3. `local_remote_drift` — local adapter (pure Dart).
4. `local_remote_hive` — local adapter (pure Dart).
5. `local_remote_rest` — remote adapter (Flutter).
6. `local_remote_supabase` — remote adapter (Flutter).
7. `local_remote_firestore` — remote adapter (Flutter).
8. `local_remote_graphql` — remote adapter (pure Dart).

Step 1 is a hard ordering dependency: every adapter declares
`local_remote_synchronization: ^0.1.0`, which cannot resolve for external
consumers until Core exists on pub.dev. Steps 2–8 have no inter-adapter
dependencies and may be published in any order or independently at their
own cadence, as long as their Core constraint remains satisfied.

### Publishing is not atomic

Each `dart pub publish` is an independent operation. A release can stop
partially — e.g. Core publishes but an adapter fails, or two adapters
publish and the rest fail. There is no rollback of a published version.
If a release is interrupted:

- Identify which packages actually reached pub.dev (`pub.dev` package
  pages or `dart pub outdated` against a scratch project).
- Resume from the first unpublished package in the order above — never
  republish an already-published version (pub.dev rejects duplicate
  versions; use a patch bump only if a published version is defective).
- If Core `0.1.0` itself is defective, publish Core `0.1.1` and update
  adapter constraints only if the defect affected the public API.

### Post-publish verification

For each published package:

1. Confirm the pub.dev page shows the correct version, rendered README,
   detected LICENSE, and dependency list.
2. In a scratch directory **outside** this workspace, create a minimal
   `pubspec.yaml` (or Flutter project) depending on the published
   package plus `local_remote_synchronization: ^0.1.0`, then run
   `dart pub get` / `flutter pub get`. Success proves hosted resolution
   works — dry-runs inside the workspace cannot prove this because the
   pub workspace resolves the constraint in-tree.
3. For adapters, confirm the resolved `local_remote_synchronization`
   version in `pubspec.lock` is the hosted `0.1.x`, not a path source.

`dart pub publish --dry-run` validates packaging, metadata, license,
README/CHANGELOG presence, and `dart analyze` on `lib/`; it does not
prove hosted dependency resolution, so adapter dry-runs fully pass only
after the Core is published (or when run inside the workspace, where the
constraint resolves locally).

## Versioning

- All packages start at `0.1.0` (initial release, pre-1.0).
- Semantic Versioning applies per package.
- Core API changes require a Core version bump; adapters pin compatible
  Core constraints (`^0.1.0` allows `0.1.x` only — tighten/loosen
  deliberately on each Core release).
- Adapters release independently when their own API/behavior changes.

## Pre-publish checklist (per package)

1. `dart pub publish --dry-run` clean (no analyzer errors; warnings
   reviewed).
2. `CHANGELOG.md` contains an entry for the version being published.
3. README install snippet matches the hosted constraint.
4. Clean git state (publish warns on uncommitted changes).
5. Publish Core before adapters in the exact order listed under
   "Release order" — publishing is not atomic; see "Publishing is not
   atomic" for partial-release handling.
6. After each publish, verify on pub.dev and via a hosted `pub get` in a
   scratch project outside the workspace.
