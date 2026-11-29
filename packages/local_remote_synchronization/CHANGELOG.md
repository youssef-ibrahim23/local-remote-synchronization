# Changelog — local_remote_synchronization

## [0.1.2]

### Documentation

- Add a runnable, dependency-free Core example demonstrating mutation
  enqueueing, engine startup, manual synchronization, and adapter contracts.
- Update installation examples to the published Core version.

## [0.1.1]

### Documentation

- Add a dedicated adapter directory with direct pub.dev links for all
  supported local storage and remote backend packages.
- Add an installation example showing how to combine the Core with
  independently versioned local and remote adapters.

## [0.1.0]

### Added

- Core contracts: `LocalStorageAdapter`, `OutboxWriter`,
  `RemoteSyncAdapter`, and `ConnectivityProvider`.
- Immutable models: `LocalMutation`, `SyncOperation`, `SyncResult`
  (`SyncSuccess`, `SyncConflict`, `SyncFailure`), and `SyncError` with
  JSON serialization and structured `SyncErrorCode` classification.
- Enums: `SyncOperationType`, `SyncOperationStatus`, `SyncErrorCode`.
- `SyncEngine` push-only orchestration with `SyncEngineConfig`,
  `SyncCycleReport`, and `SyncConflictEvent`:
  - Per-entity FIFO ordering of pending operations.
  - Single-flight cycle deduplication.
  - Startup `inFlight` recovery.
  - Connectivity-restore triggers.
  - Durable `deadLetter` persistence on conflicts and exhausted retries.
- Retry policies: `RetryPolicy` contract,
  `ExponentialBackoffRetryPolicy`, and retry scheduling via
  `nextRetryAt`/`retryAfter`.
- `deep_freeze` utility for deeply immutable JSON payloads.
- Deterministic unit tests with fake adapters (engine lifecycle, cycle,
  retry, conflict, and entity-ordering coverage; model serialization).
