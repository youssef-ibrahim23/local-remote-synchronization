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
staged:

1. **Core first** — `local_remote_synchronization` must exist on pub.dev
   before any adapter's hosted constraint can resolve for external
   consumers.
2. **Adapters** — each adapter can then be published independently at its
   own cadence as long as its Core constraint (`^0.1.0`) remains
   satisfied.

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
5. Publish Core before adapters (see release order).
