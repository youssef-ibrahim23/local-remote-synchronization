# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.0.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Added

- Implemented Core package: `local_remote_synchronization` — contracts,
  immutable models, `SyncEngine` (per-entity FIFO, single-flight cycles,
  retry policies, durable dead-letter/conflict reporting).
- Implemented local adapters: `local_remote_sqflite`,
  `local_remote_drift`, `local_remote_hive` (durable outbox persistence).
- Implemented remote adapters: `local_remote_rest`,
  `local_remote_supabase`, `local_remote_firestore`,
  `local_remote_graphql` (push-only `RemoteSyncAdapter` implementations).
- Reference Flutter application: `examples/basic_offline_first_app`.
- Architecture, package structure, adapter development, and publishing
  documentation.
- Shared `analysis_options.yaml` with strict lint rules.

### Changed

- All `packages/*` are configured for pub.dev publication (`0.1.0`):
  adapter dependencies on Core use hosted `^0.1.0` constraints resolved
  locally through the Dart pub workspace (`resolution: workspace`).
- The example app joined the pub workspace and uses hosted constraints.
- Core `fromJson` deserialization casts fixed for `strict-casts`
  compliance (publish validation).
