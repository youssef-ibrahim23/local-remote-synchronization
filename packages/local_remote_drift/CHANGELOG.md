# Changelog — local_remote_drift

## [0.1.0]

### Added

- `DriftLocalStorageAdapter` implementing Core `LocalStorageAdapter`
  inside the application's existing Drift `GeneratedDatabase` (pure
  Dart, no Flutter dependency).
- Durable SQLite outbox persistence (`sync_outbox` table) with UTC
  timestamps, JSON payload/metadata, and ordering indexes.
- Zone-based transaction atomicity via `runWithTransaction` and
  `adapter.outbox` + `refreshPendingCount()`.
- `DriftOutboxWriter`/`DriftOutboxSchema` implementing `OutboxWriter`.
- Crash recovery for `inFlight` operations
  (`recoverInFlightOperations`).
- Per-entity FIFO eligibility (`fetchEligibleOperations`) and reactive
  pending counts (`watchPendingCount`).
- Documented nested-transaction behavior for Drift 2.31+.
- Deterministic tests on in-memory SQLite via `sqlite3`/`drift`
  (no device required).
