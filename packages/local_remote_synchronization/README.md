# local_remote_synchronization

[![pub.dev](https://img.shields.io/pub/v/local_remote_synchronization.svg)](https://pub.dev/packages/local_remote_synchronization)
[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](LICENSE)

The **Core** package of the Local Remote Synchronization ecosystem.

This package contains **only** framework-agnostic abstractions and the
push-only sync engine:

- Contracts (interfaces) that adapter packages implement.
- Typed, immutable models shared across the ecosystem.
- The `SyncEngine` orchestration: durable outbox draining, per-entity
  ordering, retries, conflict reporting, and cycle reports.

It has **zero** dependency on sqflite, Drift, Hive, Firebase, Supabase,
REST clients, GraphQL clients, or any connectivity library. All
integrations depend on this package, never the other way around.

---

## Package Layout

```
lib/src/
├── contracts/      LocalStorageAdapter, RemoteSyncAdapter,
│                   ConnectivityProvider, OutboxWriter
├── models/         LocalMutation, SyncOperation, SyncResult
│                   (SyncSuccess / SyncFailure / SyncConflict), SyncError
├── enums/          SyncOperationType, SyncOperationStatus, SyncErrorCode
├── engine/         SyncEngine, SyncEngineConfig, SyncCycleReport,
│                   SyncConflictEvent, RetryPolicy,
│                   ExponentialBackoffRetryPolicy
└── utils/          Internal helpers (deep immutability)
```

---

## Contracts

| Contract | Role |
|---|---|
| `LocalStorageAdapter` | Durable outbox persistence: transactions, eligibility fetches, lifecycle transitions (`markInFlight`/`markSucceeded`/`markFailed`/`markDeadLetter`), crash recovery, pending-count stream. |
| `OutboxWriter` | Enqueue a `LocalMutation` as a `SyncOperation` — used inside `runInTransaction` so domain writes and outbox entries commit atomically. |
| `RemoteSyncAdapter` | Push a single `SyncOperation` and return a `SyncResult`. Implemented by the REST, Supabase, Firestore, and GraphQL adapter packages. |
| `ConnectivityProvider` | `isConnected` snapshot plus `onConnectivityChanged` stream. |

## Models

- `LocalMutation` — an application-level change to persist locally.
- `SyncOperation` — the durable outbox record pushed to the remote:
  `operationId`, stable `idempotencyKey`, `entityType`/`entityId`,
  `type` (`create`/`update`/`delete`), immutable `payload`/`metadata`,
  lifecycle `status`, `attemptCount`, `sequenceNumber`, `nextRetryAt`,
  and `lastError`.
- `SyncResult` — sealed hierarchy: `SyncSuccess` (optional
  `remoteVersion`, `serverTimestamp`, `syncedData`), `SyncConflict`
  (required `remoteSnapshot`, optional `remoteVersion`), `SyncFailure`
  (`SyncError`).
- `SyncError` — structured `SyncErrorCode`, message, `isRetryable`,
  optional `retryAfter`/`statusCode`, plus in-memory-only `cause` and
  `stackTrace` (never serialized).

All models are deeply immutable and support JSON round-trips.

---

## SyncEngine

`SyncEngine` orchestrates a **push-only** sync cycle over the durable
outbox. It is pure Dart and owns no timers or platform scheduling.

```dart
final engine = SyncEngine(
  localStorage: myLocalStorageAdapter,   // sqflite / drift / hive
  remoteSync: myRemoteSyncAdapter,       // rest / supabase / firestore / graphql
  connectivity: myConnectivityProvider,
  config: SyncEngineConfig(batchSize: 50, maxConcurrency: 5),
);

await engine.start();          // startup recovery + connectivity monitoring
final report = await engine.syncNow();
await engine.dispose();
```

A complete runnable example with small in-memory adapters is available in
[`example/main.dart`](example/main.dart). It demonstrates the Core contracts
without selecting a database or backend. The in-memory implementations are
for demonstration only; use one of the durable local adapters and a real
remote adapter in production.

### Lifecycle

- `start()` — idempotent and safe for concurrent calls. On startup the
  engine calls `recoverInFlightOperations()` once (operations stuck in
  `inFlight` from a crash return to `pending`/`failed` per the storage
  adapter), subscribes to `onConnectivityChanged` **before** sampling
  `isConnected` (no transition is missed), then marks itself started and
  optionally triggers an initial sync (`syncOnStart`, default `true`).
- `syncNow()` — requires `start()` to have completed. Returns the
  in-flight cycle's report if a cycle is already running
  (**single-flight**: concurrent calls share one cycle — no overlapping
  cycles, ever).
- `dispose()` — idempotent; awaits startup/cycle completion, cancels the
  connectivity subscription, and closes internal stream controllers. It
  does **not** close the injected adapters — the application owns their
  lifecycles. `start()`/`syncNow()` after dispose throw `StateError`.
- `isRunning` reports whether the engine is started and not disposed.

### Cycle behavior

Each cycle produces exactly one immutable `SyncCycleReport`
(`fetched`, `succeeded`, `failed`, `conflicted`, `deadLettered`,
`storageErrors`, `cycleError`, `skippedOffline`, `isSuccess`),
available via `syncNow()` and the `reports` broadcast stream.

1. A single immutable eligibility cutoff is captured at cycle start;
   every batch fetch uses it, so an operation whose retry becomes due
   mid-cycle is not retried in that cycle.
2. `fetchEligibleOperations(now:, limit:, preservePerEntityOrder: true)`
   returns candidates; results are deduplicated by `operationId` and
   previously attempted IDs are filtered out.
3. Operations are grouped by entity and each group is sorted by
   `(sequenceNumber ?? 0, createdAt, operationId)`; **only the earliest
   operation per entity is selected** per pass — strict per-entity FIFO.
4. Selected operations are claimed via `markInFlight` (all claims in a
   concurrency chunk complete before any push starts) and pushed through
   `RemoteSyncAdapter` with up to `maxConcurrency` in flight.
5. When an entity's operation ends in a failure, conflict, dead-letter,
   protocol violation, or unknown-state storage transition, that entity
   is **blocked for the remainder of the cycle**; later operations for
   the same entity wait for a subsequent cycle. Successful pushes do not
   block the entity.

### Retry policy

`RetryPolicy` decides retry scheduling for `SyncFailure` results
(including unexpected push exceptions, which are wrapped as retryable
failures):

- `shouldDeadLetter(attemptCount, error)` — `attemptCount` is the number
  of **completed** push attempts (`operation.attemptCount + 1`).
- `computeDelay(attemptCount, error)` — delay until the next attempt;
  the engine converts it to an absolute `nextRetryAt` via its clock and
  calls `markFailed`.

When `retryPolicy` is omitted, `ExponentialBackoffRetryPolicy` is used:
delay doubles per attempt from `initialDelay` (default 1s) up to
`maxDelay` (default 5m) with ±`jitterFactor` (default 0.2) jitter; an
operation is dead-lettered when the error is non-retryable or
`attemptCount >= maxAttempts` (default 10). `SyncError.retryAfter` is
honored as a **minimum** delay and is never capped by `maxDelay`.

Retries happen on **future sync cycles** — there is no timer or
background scheduler; an operation becomes eligible again only when its
`nextRetryAt` is due and a new cycle runs (manually via `syncNow()`, on
startup, or on connectivity restore when `syncOnConnectivityRestore` is
enabled). `syncWhenOffline` (default `false`) controls whether cycles
run while `isConnected` is `false`; offline cycles report
`skippedOffline`.

A `SyncResult` whose `operationId` does not match the pushed operation
is a non-retryable protocol violation and is dead-lettered.

### Conflicts

A `SyncConflict` result is **not** retried. After `markDeadLetter`
succeeds durably, the engine emits a `SyncConflictEvent` (the
pre-transition `SyncOperation` snapshot plus the `SyncConflict`) on the
`conflicts` broadcast stream and increments `conflicted`/`deadLettered`.

The `conflicts` stream is an **ephemeral broadcast notification, not
durable storage**: if no listener is attached when the event fires, it
is lost; `remoteSnapshot` is not persisted separately. Events are
delivered asynchronously — listeners should not assume delivery before
`syncNow()`'s report completes. The Core provides **no** automatic
conflict resolution or discard workflow; the application decides how to
handle dead-lettered conflicts.

### Storage errors

`markSucceeded`/`markFailed`/`markDeadLetter` failures are
operation-level: they increment `SyncCycleReport.storageErrors`, do not
increment the corresponding outcome counter, and do not abort the cycle.
Persisted state is unknown after such a failure. Cycle-level storage
failures (`fetchEligibleOperations`, `markInFlight`) set `cycleError`
and abort the cycle. `SyncCycleReport.isSuccess` is `false` whenever
`storageErrors > 0` or `cycleError != null`.

---

## Delivery & idempotency guarantees

- **Push-only.** No pull synchronization exists.
- **At-least-once delivery.** A push may execute more than once (crash
  after remote success but before local `markSucceeded`, retries, etc.).
  **Exactly-once execution is not guaranteed** — the remote backend
  must enforce idempotency, typically by deduplicating on
  `SyncOperation.idempotencyKey`, which is stable across retries.
- **No guaranteed background execution.** Cycles run when `syncNow()`
  is called, on startup, or on connectivity restore — all in-process.
  There is no WorkManager/BGTaskScheduler integration; OS-level
  background scheduling is the application's responsibility.
- **No automatic conflict resolution.** Conflicts are dead-lettered and
  surfaced via `SyncConflictEvent`; resolution policy is application-owned.

---

## Installation

```yaml
dependencies:
  local_remote_synchronization: ^0.1.2
```

For monorepo development, use a `path` dependency or `melos bootstrap`
instead.

---

## Available Adapters

The Core package provides the synchronization engine and shared contracts. It does not bundle concrete local database or remote backend integrations. Install the separate adapter packages that match your application.

### Local Storage Adapters

Choose **one** local storage adapter:

| Storage | Package |
|---|---|
| Sqflite | [local_remote_sqflite](https://pub.dev/packages/local_remote_sqflite) |
| Drift | [local_remote_drift](https://pub.dev/packages/local_remote_drift) |
| Hive | [local_remote_hive](https://pub.dev/packages/local_remote_hive) |

### Remote Backend Adapters

Choose the remote backend adapter that matches your server:

| Backend | Package |
|---|---|
| Supabase | [local_remote_supabase](https://pub.dev/packages/local_remote_supabase) |
| REST API | [local_remote_rest](https://pub.dev/packages/local_remote_rest) |
| Cloud Firestore | [local_remote_firestore](https://pub.dev/packages/local_remote_firestore) |
| GraphQL | [local_remote_graphql](https://pub.dev/packages/local_remote_graphql) |

You can combine one local storage adapter with one remote backend adapter. For example, to use Sqflite locally and Cloud Firestore remotely:

```yaml
dependencies:
  local_remote_synchronization: ^0.1.2
  local_remote_sqflite: ^0.1.0
  local_remote_firestore: ^0.1.0
```

Each adapter is versioned and published independently. See its pub.dev page for setup instructions and configuration details.

---

## Architectural Constraints

1. The UI **must** read from local storage, not directly from the remote.
2. Local writes **must** be persisted immediately before sync is attempted.
3. A local mutation and its pending sync operation **must** be persisted atomically.
4. The remote adapter **must not** know which local database is in use.
5. The Core **must** remain independent of all concrete adapters.
6. All operations **must** be designed for idempotency.

---

## License

MIT — see [LICENSE](LICENSE).
