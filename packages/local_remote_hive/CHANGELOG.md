# Changelog — local_remote_hive

## [0.1.0]

### Added

- `HiveLocalStorageAdapter` implementing Core `LocalStorageAdapter`
  using application-owned Hive boxes (pure Dart, all platforms).
- Single-snapshot outbox persistence with serialized mutations via
  `runWithTransaction` and `adapter.outbox` + `refreshPendingCount()`.
- Snapshot versioning with automatic migration between schema versions.
- Corruption detection with structured failure reporting.
- Crash recovery for `inFlight` operations
  (`recoverInFlightOperations`).
- Per-entity FIFO eligibility (`fetchEligibleOperations`) and reactive
  pending counts (`watchPendingCount`).
- Deterministic unit tests with in-memory Hive (no device required).

### Known limitations

- A single Hive box write is not an unconditional crash-atomic or ACID
  guarantee; Hive may buffer writes in memory before flushing to disk.
  Weaker consistency than SQLite-backed adapters — see README.
