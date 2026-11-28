# Changelog — local_remote_sqflite

## [0.1.0]

### Added

- `SqfliteLocalStorageAdapter` implementing Core `LocalStorageAdapter`
  with a durable SQLite outbox (`sync_outbox` table, UTC timestamps,
  JSON payload/metadata, ordering indexes).
- Transaction-safe domain writes + outbox enqueue via
  `runWithTransaction` and `outboxFor(txn)`.
- `SqfliteOutboxWriter`/`SqfliteOutboxSchema` implementing `OutboxWriter`.
- Crash recovery for `inFlight` operations
  (`recoverInFlightOperations`).
- Per-entity FIFO eligibility (`fetchEligibleOperations`) and reactive
  pending counts (`watchPendingCount`).
- `refreshPendingCount()` for race-free pending-count updates.
- Deterministic tests via `sqflite_common_ffi` (no device required).
