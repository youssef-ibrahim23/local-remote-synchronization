# basic_offline_first_app

A reference Flutter application demonstrating how to build a production-quality
**Offline-First** app using the `local_remote_synchronization` ecosystem.

> **Status**: reference application — push-only sync to Cloud Firestore.

---

## Purpose

This example shows how to wire the synchronisation ecosystem into a minimal but
realistic Flutter application. It uses a **Todo** domain and demonstrates:

- Creating, updating, and deleting Todos while offline.
- Displaying data exclusively from local SQLite storage.
- Tracking pending outbox operations and sync status.
- Manually triggering synchronisation via a button.
- Showing sync progress and errors in the UI.
- Automatic sync on connectivity restoration.
- Retry behaviour using `ExponentialBackoffRetryPolicy`.
- Conflict event subscription (surfaced as a UI error message).
- Proper disposal of subscriptions, engine, and app-owned resources.

This is an **architectural reference application**, not a UI showcase. The UI
is intentionally simple.

---

## Architecture

```
┌────────────────────────────────────────────────────────────────────┐
│                        Flutter Application                         │
│                                                                    │
│  main.dart                                                         │
│    └── AppInitializer                                              │
│          ├── opens SQLite database                                 │
│          ├── SqfliteLocalStorageAdapter  (local_remote_sqflite)    │
│          ├── TodoRepository              (app-owned)               │
│          ├── ConnectivityPlusProvider    (app-owned adapter)       │
│          ├── Firebase.initializeApp() + FirebaseFirestore.instance │
│          ├── FirestoreRemoteSyncAdapter  (local_remote_firestore)  │
│          └── SyncEngine                 (local_remote_synchron…)   │
│                                                                    │
│  TodoAppState  (ChangeNotifier)                                    │
│    ├── reads from TodoRepository (local only)                      │
│    ├── subscribes to SyncEngine.reports                            │
│    ├── subscribes to SyncEngine.conflicts                          │
│    └── subscribes to SqfliteLocalStorageAdapter.watchPendingCount  │
│                                                                    │
│  TodoListScreen                                                    │
│    └── listens to TodoAppState → rebuilds on change               │
└────────────────────────────────────────────────────────────────────┘
```

**Dependency direction**: Application → Core + selected adapters.
No adapter-to-adapter dependencies. Core remains Pure Dart with no Flutter
dependency. The UI and `TodoRepository` never touch Firestore directly — all
remote access goes through `SyncEngine` → `FirestoreRemoteSyncAdapter`.

---

## Project Layout

```
lib/
  main.dart                       Entry point
  app/
    app_initializer.dart          Lifecycle owner: DB, Firebase, engine
  domain/
    todo.dart                     Todo model (app-owned)
  data/
    todo_repository.dart          CRUD + atomic outbox enqueue
  sync/
    connectivity_plus_provider.dart  ConnectivityProvider adapter
    todo_firestore_config.dart       Firestore adapter configuration
  state/
    todo_app_state.dart           ChangeNotifier state container
  ui/
    todo_list_screen.dart         Screen widget

test/
  app_initializer_test.dart       Lifecycle & injection tests
  integration/
    todo_integration_test.dart    Integration tests (sqflite_common_ffi
                                  + fake_cloud_firestore)
```

---

## Local-First Persistence

The application owns its `todos` table and domain model.
The Sqflite adapter owns only its durable `sync_outbox` table.

Every local mutation atomically:
1. Writes the domain row to `todos`.
2. Enqueues the corresponding `SyncOperation` into `sync_outbox`.

Both writes use the same native Sqflite `Transaction` via
`SqfliteLocalStorageAdapter.runWithTransaction`. If either write fails, the
transaction rolls back and neither write is persisted.

The UI always reads from local storage. It never makes remote calls directly.

---

## Remote Firestore Backend

The remote adapter is `FirestoreRemoteSyncAdapter` from
`local_remote_firestore`, configured in `lib/sync/todo_firestore_config.dart`.

### Collections

| Collection | Document ID | Contents |
|---|---|---|
| `todos` | Todo UUID (`SyncOperation.entityId`) | `id`, `title`, `completed` |
| `_sync_operations` | `op_<sha256(idempotencyKey)>` | Idempotency ledger record |

The ledger record stores the operation identity (`operationId`,
`entityType`, `entityId`, `operationType`), a SHA-256 payload fingerprint,
the acknowledged `remoteVersion`/`syncedData`, and `status: 'applied'`.

### Idempotency & delivery semantics

Delivery is **at-least-once**, not exactly-once. Each mutation and its
ledger entry are written inside a single Firestore transaction:

- A retry of an already-applied operation replays the recorded result
  without re-applying the mutation.
- Reusing the same idempotency key with a different operation identity or
  payload is rejected as a non-retryable validation failure.
- Side effects outside the Firestore transaction are not covered.

There is no exactly-once guarantee — do not claim one.

### Conflict detection

This example does not configure `versionField`, so the adapter performs no
optimistic concurrency checks. If `SyncConflict` results occur (for example
from adapter-level validation), Core persists them as dead-letter and emits
them on `SyncEngine.conflicts`, which the UI surfaces as an error message.
There is **no automatic conflict resolution**.

---

## Firebase Project Setup

**A Firebase project and valid platform configuration are a startup
prerequisite for this reference app.** `AppInitializer.start()` calls
`Firebase.initializeApp()` and then `FirebaseFirestore.instance` before the
UI is shown; if Firebase initialization fails, startup fails and the app
never reaches the local SQLite UI. Firebase initialization errors are not
swallowed and there is no local-only fallback adapter.

Once Firebase is initialized, the app remains fully usable **offline**:
domain data and mutations live in local SQLite, internet connectivity is
not required for local Todo CRUD, pending operations stay durable in the
SQLite outbox, and remote synchronization resumes automatically when
connectivity is restored.

The `android/` and `ios/` directories currently contain only Flutter
generated stubs — there is no real platform project yet
(`flutterfire configure` does **not** create platform projects). Complete
the following steps once:

### 1. Generate the platform projects

From the example app directory, regenerate the missing Android/iOS
scaffolding with the Flutter CLI:

```sh
cd examples/basic_offline_first_app
flutter create --platforms=android,ios .
```

This adds the real `android/app/build.gradle`, `AndroidManifest.xml`,
Gradle wrapper, iOS `Podfile`/Xcode project, and bundle identifiers
without touching `lib/` or `test/`.

### 2. Install the FlutterFire CLI

```sh
dart pub global activate flutterfire_cli
```

### 3. Configure the Firebase project

```sh
flutterfire configure
```

The CLI will prompt you to log in, select or create a Firebase project,
and register the Android and iOS applications. It then:

- Generates `lib/firebase_options.dart` (gitignored).
- Writes `android/app/google-services.json` (gitignored).
- Writes `ios/Runner/GoogleService-Info.plist` (gitignored).

> All Firebase configuration files listed above are excluded via the
> repository `.gitignore`. Do not commit them — they are project-specific
> and may contain sensitive identifiers.

### 4. Enable Cloud Firestore

In the Firebase console, create a **Cloud Firestore** database (production
mode) in your project and apply the Security Rules below.

### 5. Verify native plugin setup

After `flutter create` and `flutterfire configure`, run:

```sh
flutter pub get
flutter analyze
```

Confirm that `firebase_core`, `cloud_firestore`, and the
`FlutterFire` plugins resolve and that no platform errors appear. On iOS,
`pod install` runs automatically on the first `flutter run`/`flutter build`.

### 6. Initialize Firebase in code

`AppInitializer` currently calls `Firebase.initializeApp()` with no
options, which reads the native configuration files placed by
`flutterfire configure`. If you prefer Dart-side configuration instead,
generate `lib/firebase_options.dart` via `flutterfire configure` and pass
`DefaultFirebaseOptions.currentPlatform` to `Firebase.initializeApp()` —
note that file is gitignored, so each developer must generate their own.

> **Testability**: `AppInitializer` accepts an `initializeFirestore`
> parameter, so tests inject `FakeFirebaseFirestore` and never need a
> real Firebase project, credentials, or network access.

---

## Firestore Security Rules

Both collections must be covered by Firestore Security Rules. **This
example does not implement authentication**, so the rules below require an
authenticated principal — with no sign-in flow, every request is denied.

Minimum rules for an authenticated app:

```
rules_version = '2';
service cloud.firestore {
  match /databases/{database}/documents {
    match /todos/{todoId} {
      allow read, write: if request.auth != null;
    }
    match /_sync_operations/{operationId} {
      allow read, write: if request.auth != null;
    }
  }
}
```

For **local development only**, you may temporarily use
`allow read, write: if true;` — this is acceptable for prototyping but is
**not** a production configuration and must never ship to a real backend.

---

## Running the App

**Prerequisite**: complete the [Firebase Project Setup](#firebase-project-setup)
above — a configured Firebase project is required for the app to start.

```sh
cd examples/basic_offline_first_app
flutter pub get
flutter run
```

Once Firebase is initialized, the app works fully offline: Todos are read
from and written to local SQLite, and pending outbox operations remain
durable until connectivity is restored and `SyncEngine` pushes them to
Firestore. Internet access is only needed at startup (Firebase
initialization) and during sync cycles.

---

## Running the Tests

Tests use `sqflite_common_ffi` (real SQLite in process) and
`fake_cloud_firestore` (in-memory Firestore). **No Firebase project,
credentials, or network access is required.**

```sh
cd examples/basic_offline_first_app
flutter test
```

Coverage includes:

- Atomic local mutation + outbox enqueue (real SQLite transactions).
- Transaction rollback leaves no partial writes.
- `SyncEngine` lifecycle, retries, and failure handling via deterministic
  fakes.
- End-to-end pushes through the real `FirestoreRemoteSyncAdapter` against
  `FakeFirebaseFirestore`: document creation with the Todo ID as the
  Firestore document ID, field contents, idempotency-ledger writes,
  update, and delete.
- `AppInitializer` lifecycle: Firebase/Firestore injection, partial
  startup cleanup, and startup/disposal race coordination.

---

## Sync Engine Lifecycle

```
AppInitializer.start()
  ├── opens SQLite database
  ├── SqfliteLocalStorageAdapter.ensureInitialized()
  ├── Firebase.initializeApp() → FirebaseFirestore.instance
  │     (injectable via initializeFirestore for tests)
  ├── builds FirestoreRemoteSyncAdapter (owns no disposable resources)
  ├── creates SyncEngine(localStorage, remoteSync, connectivity, ...)
  ├── TodoAppState.attachEngine(engine, watchPendingCount())
  │     ├── subscribes SyncEngine.reports   → updates UI sync summary
  │     ├── subscribes SyncEngine.conflicts → surfaces conflict messages
  │     └── subscribes watchPendingCount    → shows outbox badge
  └── SyncEngine.start()         ← recovers stale inFlight ops
                                   subscribes connectivity
                                   triggers initial sync if online

AppInitializer.dispose()          ← idempotent; also runs on partial start failure
  ├── TodoAppState.dispose()      ← cancels stream subscriptions
  ├── SyncEngine.dispose()        ← waits for active cycle; closes streams
  ├── (Firestore adapter holds no resources; FirebaseFirestore.instance and
  │    the Firebase app are never disposed by the app)
  ├── SqfliteLocalStorageAdapter.dispose()
  └── Database.close()
```

> **Lifecycle note:** In `main.dart`, `AppInitializer.dispose()` is wired to
> the root widget's `State.dispose()`. Flutter widget disposal is **not** a
> guaranteed process-shutdown callback (the OS can terminate the process
> without running `dispose()`). Crash recovery relies on the durable SQLite
> outbox and `SyncEngine.start()` recovering any stale `inFlight` operations
> on next launch.

---

## Known Limitations

- **Pull synchronisation** is not implemented. This is a push-only outbox;
  remote changes are never read back into the app.
- **No Firestore snapshot listeners** — the adapter performs transactional
  writes only.
- **Conflict resolution** is not implemented. Conflicts are dead-lettered
  and require manual intervention.
- **Background execution** is platform-controlled. The app does not register
  WorkManager or BGTaskScheduler jobs. Sync runs while the app is in the
  foreground or the process is alive — there is no guaranteed background
  execution after process termination.
- **At-least-once delivery** — retries can re-push operations; the
  `_sync_operations` ledger deduplicates applied operations but does not
  provide exactly-once semantics.
- **Hive consistency**: Hive does not support ACID transactions. Domain
  writes and outbox enqueues cannot be made fully atomic. Use Sqflite or
  Drift for production reliability.
