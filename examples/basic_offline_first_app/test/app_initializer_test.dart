import 'dart:async';
import 'dart:io';

import 'package:basic_offline_first_app/app/app_initializer.dart';
import 'package:basic_offline_first_app/data/todo_repository.dart';
import 'package:basic_offline_first_app/domain/todo.dart';
import 'package:basic_offline_first_app/sync/todo_firestore_config.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:local_remote_sqflite/local_remote_sqflite.dart';
import 'package:local_remote_synchronization/local_remote_synchronization.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  sqfliteFfiInit();

  late Directory tempDir;
  late String dbPath;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('app_init_test_');
    dbPath = '${tempDir.path}/app_init.db';
  });

  tearDown(() async {
    if (tempDir.existsSync()) {
      await tempDir.delete(recursive: true);
    }
  });

  Future<Database> openTestDb() => databaseFactoryFfi.openDatabase(
        dbPath,
        options: OpenDatabaseOptions(
          version: 1,
          onCreate: (db, _) async {
            await TodoRepository.createSchema(db);
            await SqfliteOutboxSchema.createSchema(db);
          },
        ),
      );

  group('AppInitializer Firestore injection & ownership', () {
    test(
        'passes the initialized FirebaseFirestore instance to the remote '
        'adapter factory', () async {
      final firestore = FakeFirebaseFirestore();
      FirebaseFirestore? received;

      final initializer = AppInitializer(
        openDb: openTestDb,
        createConnectivityProvider: _AlwaysOffline.new,
        initializeFirestore: () async => firestore,
        createRemoteAdapter: (instance) {
          received = instance;
          return buildFirestoreAdapter(firestore: instance);
        },
        syncConfig: SyncEngineConfig(
          syncOnStart: false,
          syncOnConnectivityRestore: false,
        ),
      );
      addTearDown(initializer.dispose);

      await initializer.start();

      expect(received, same(firestore));
    });

    test(
        'dispose does not dispose the injected Firestore instance and is '
        'idempotent', () async {
      final firestore = FakeFirebaseFirestore();
      final initializer = AppInitializer(
        openDb: openTestDb,
        createConnectivityProvider: _AlwaysOffline.new,
        initializeFirestore: () async => firestore,
        syncConfig: SyncEngineConfig(
          syncOnStart: false,
          syncOnConnectivityRestore: false,
        ),
      );

      await initializer.start();
      await initializer.dispose();

      // The Firestore instance remains fully usable — AppInitializer never
      // owns or disposes Firebase resources.
      await firestore.collection('probe').doc('x').set(const {'a': 1});
      expect(
        (await firestore.collection('probe').doc('x').get()).data(),
        {'a': 1},
      );

      // Repeated and concurrent dispose calls share the same completion.
      await Future.wait([initializer.dispose(), initializer.dispose()]);
    });
  });

  group('AppInitializer partial startup failure cleanup', () {
    test('cleans up cleanly when database opening fails', () async {
      final initializer = AppInitializer(
        openDb: () async => throw StateError('db open failed'),
        createConnectivityProvider: _AlwaysOffline.new,
        initializeFirestore: _fakeFirestore,
      );

      await expectLater(initializer.start(), throwsStateError);
      expect(() => initializer.appState, throwsStateError);
      await expectLater(initializer.dispose(), completes);
      expect(initializer.start, throwsStateError);
    });

    test('closes DB when adapter ensureInitialized() fails', () async {
      late Database openedDb;
      final initializer = AppInitializer(
        openDb: () async {
          openedDb = await openTestDb();
          // Close the DB immediately so ensureInitialized() fails.
          await openedDb.close();
          return openedDb;
        },
        createConnectivityProvider: _AlwaysOffline.new,
        initializeFirestore: _fakeFirestore,
      );

      await expectLater(initializer.start(), throwsA(anything));
      expect(openedDb.isOpen, isFalse);
      expect(() => initializer.appState, throwsStateError);
      await expectLater(initializer.dispose(), completes);
    });

    test('closes DB and storage adapter when remote adapter creation fails',
        () async {
      late Database openedDb;
      var storageStreamClosed = false;

      final initializer = AppInitializer(
        openDb: () async => openedDb = await openTestDb(),
        createStorageAdapter: (db) {
          final adapter = SqfliteLocalStorageAdapter(database: db);
          adapter.watchPendingCount().listen(
                (_) {},
                onDone: () => storageStreamClosed = true,
              );
          return adapter;
        },
        createConnectivityProvider: _AlwaysOffline.new,
        initializeFirestore: _fakeFirestore,
        createRemoteAdapter: (_) => throw StateError('remote config failed'),
      );

      await expectLater(initializer.start(), throwsStateError);

      expect(storageStreamClosed, isTrue);
      expect(openedDb.isOpen, isFalse);
      expect(() => initializer.appState, throwsStateError);
      await expectLater(initializer.dispose(), completes);
    });

    test('cleans up all resources when engine startup fails', () async {
      late Database openedDb;
      var storageStreamClosed = false;

      final initializer = AppInitializer(
        openDb: () async => openedDb = await openTestDb(),
        createStorageAdapter: (db) {
          final adapter = SqfliteLocalStorageAdapter(database: db);
          adapter.watchPendingCount().listen(
                (_) {},
                onDone: () => storageStreamClosed = true,
              );
          return adapter;
        },
        createConnectivityProvider: _ThrowingConnectivity.new,
        initializeFirestore: _fakeFirestore,
      );

      await expectLater(
        initializer.start(),
        throwsA(isA<FormatException>()),
      );

      expect(storageStreamClosed, isTrue);
      expect(openedDb.isOpen, isFalse);
      expect(() => initializer.appState, throwsStateError);
    });

    test('repeated start() calls throw StateError', () async {
      final initializer = AppInitializer(
        openDb: openTestDb,
        createConnectivityProvider: _AlwaysOffline.new,
        initializeFirestore: _fakeFirestore,
        syncConfig: SyncEngineConfig(
          syncOnStart: false,
          syncOnConnectivityRestore: false,
        ),
      );
      addTearDown(initializer.dispose);

      await initializer.start();
      expect(initializer.start, throwsStateError);
    });
  });

  group('AppInitializer stream subscription timing', () {
    test('initial automatic sync report on start() is not missed by appState',
        () async {
      // Seed a pending todo before AppInitializer.start().
      final seedDb = await openTestDb();
      final seedStorage = SqfliteLocalStorageAdapter(database: seedDb);
      await seedStorage.ensureInitialized();
      final seedRepo = TodoRepository(
        database: seedDb,
        storageAdapter: seedStorage,
      );
      await seedRepo.create(const Todo(id: 'seed-1', title: 'Pending todo'));
      await seedStorage.dispose();
      await seedDb.close();

      final reportReceived = Completer<void>();
      final firestore = FakeFirebaseFirestore();

      final initializer = AppInitializer(
        openDb: openTestDb,
        createConnectivityProvider: _AlwaysOnline.new,
        initializeFirestore: () async => firestore,
        syncConfig: SyncEngineConfig(
          syncOnConnectivityRestore: false,
        ),
      );
      addTearDown(initializer.dispose);

      await initializer.start();

      final state = initializer.appState;
      void checkReport() {
        if (state.lastSyncAt != null && !reportReceived.isCompleted) {
          reportReceived.complete();
        }
      }

      state.addListener(checkReport);
      checkReport();

      await reportReceived.future.timeout(const Duration(seconds: 5));
      state.removeListener(checkReport);

      expect(state.lastSyncSucceeded, 1);
      expect(state.lastSyncFailed, 0);
      expect(state.lastSyncError, isNull);
    });
  });

  group('AppInitializer startup/disposal race coordination', () {
    test('Test A — dispose while database opening prevents further init',
        () async {
      final dbOpened = Completer<void>();
      final dbGate = Completer<Database>();
      var storageCreated = false;
      var connectivityCreated = false;
      var remoteCreated = false;

      final initializer = AppInitializer(
        openDb: () {
          dbOpened.complete();
          return dbGate.future;
        },
        createStorageAdapter: (db) {
          storageCreated = true;
          return SqfliteLocalStorageAdapter(database: db);
        },
        createConnectivityProvider: () {
          connectivityCreated = true;
          return _AlwaysOffline();
        },
        initializeFirestore: _fakeFirestore,
        createRemoteAdapter: (firestore) {
          remoteCreated = true;
          return buildFirestoreAdapter(firestore: firestore);
        },
      );

      final startFuture = initializer.start();
      await dbOpened.future;

      var disposeCompleted = false;
      final disposeFuture = initializer.dispose().then((_) {
        disposeCompleted = true;
      });

      // dispose() must wait while start() is still opening the DB.
      await Future<void>.delayed(Duration.zero);
      expect(disposeCompleted, isFalse);

      final realDb = await openTestDb();
      dbGate.complete(realDb);

      await Future.wait([startFuture, disposeFuture]);

      expect(disposeCompleted, isTrue);
      expect(realDb.isOpen, isFalse);
      expect(storageCreated, isFalse);
      expect(connectivityCreated, isFalse);
      expect(remoteCreated, isFalse);
      expect(() => initializer.appState, throwsStateError);
      await expectLater(initializer.dispose(), completes);
    });

    test(
        'Test B — dispose during storage initialization cleans up & skips '
        'engine', () async {
      final executeEntered = Completer<void>();
      final executeGate = Completer<void>();
      var storageStreamClosed = false;
      var connectivityCreated = false;
      var remoteCreated = false;
      late Database realDb;

      final initializer = AppInitializer(
        openDb: () async {
          realDb = await openTestDb();
          return _GatedExecuteDatabase(
            realDb,
            onFirstExecute: () {
              if (!executeEntered.isCompleted) executeEntered.complete();
              return executeGate.future;
            },
          );
        },
        createStorageAdapter: (db) {
          final adapter = SqfliteLocalStorageAdapter(database: db);
          adapter.watchPendingCount().listen(
                (_) {},
                onDone: () => storageStreamClosed = true,
              );
          return adapter;
        },
        createConnectivityProvider: () {
          connectivityCreated = true;
          return _AlwaysOffline();
        },
        initializeFirestore: _fakeFirestore,
        createRemoteAdapter: (firestore) {
          remoteCreated = true;
          return buildFirestoreAdapter(firestore: firestore);
        },
      );

      final startFuture = initializer.start();
      await executeEntered.future;

      var disposeCompleted = false;
      final disposeFuture = initializer.dispose().then((_) {
        disposeCompleted = true;
      });

      await Future<void>.delayed(Duration.zero);
      expect(disposeCompleted, isFalse);

      executeGate.complete();
      await Future.wait([startFuture, disposeFuture]);

      expect(disposeCompleted, isTrue);
      expect(storageStreamClosed, isTrue);
      expect(realDb.isOpen, isFalse);
      expect(connectivityCreated, isFalse);
      expect(remoteCreated, isFalse);
      expect(() => initializer.appState, throwsStateError);
    });

    test('Test C — dispose during engine startup cleans up all resources',
        () async {
      final connStarted = Completer<void>();
      final connGate = Completer<bool>();
      var storageStreamClosed = false;
      late Database realDb;

      final initializer = AppInitializer(
        openDb: () async => realDb = await openTestDb(),
        createStorageAdapter: (db) {
          final adapter = SqfliteLocalStorageAdapter(database: db);
          adapter.watchPendingCount().listen(
                (_) {},
                onDone: () => storageStreamClosed = true,
              );
          return adapter;
        },
        createConnectivityProvider: () => _GatedConnectivity(
          onIsConnected: () {
            if (!connStarted.isCompleted) connStarted.complete();
            return connGate.future;
          },
        ),
        initializeFirestore: _fakeFirestore,
      );

      final startFuture = initializer.start();
      await connStarted.future;

      var disposeCompleted = false;
      final disposeFuture = initializer.dispose().then((_) {
        disposeCompleted = true;
      });

      await Future<void>.delayed(Duration.zero);
      expect(disposeCompleted, isFalse);

      connGate.complete(false);
      await Future.wait([startFuture, disposeFuture]);

      expect(disposeCompleted, isTrue);
      expect(storageStreamClosed, isTrue);
      expect(realDb.isOpen, isFalse);
      expect(() => initializer.appState, throwsStateError);
    });

    test('Test D — concurrent dispose calls during startup share one future',
        () async {
      final connStarted = Completer<void>();
      final connGate = Completer<bool>();
      var storageStreamClosed = false;
      late Database realDb;

      final initializer = AppInitializer(
        openDb: () async => realDb = await openTestDb(),
        createStorageAdapter: (db) {
          final adapter = SqfliteLocalStorageAdapter(database: db);
          adapter.watchPendingCount().listen(
                (_) {},
                onDone: () => storageStreamClosed = true,
              );
          return adapter;
        },
        createConnectivityProvider: () => _GatedConnectivity(
          onIsConnected: () {
            if (!connStarted.isCompleted) connStarted.complete();
            return connGate.future;
          },
        ),
        initializeFirestore: _fakeFirestore,
      );

      final startFuture = initializer.start();
      await connStarted.future;

      final d1 = initializer.dispose();
      final d2 = initializer.dispose();
      final d3 = initializer.dispose();
      expect(identical(d1, d2), isTrue);
      expect(identical(d2, d3), isTrue);

      connGate.complete(false);
      await Future.wait([startFuture, d1, d2, d3]);

      expect(storageStreamClosed, isTrue);
      expect(realDb.isOpen, isFalse);
      expect(() => initializer.appState, throwsStateError);
    });

    test(
        'Test E — dispose() during startup-failure cleanup shares the same '
        'Future and preserves the original exception', () async {
      final closeEntered = Completer<void>();
      final closeGate = Completer<void>();
      var storageStreamClosed = false;
      var dbCloseCount = 0;
      late Database realDb;

      final initializer = AppInitializer(
        openDb: () async {
          realDb = await openTestDb();
          return _GatedExecuteDatabase(
            realDb,
            onClose: () async {
              dbCloseCount++;
              if (!closeEntered.isCompleted) closeEntered.complete();
              await closeGate.future;
            },
          );
        },
        createStorageAdapter: (db) {
          final adapter = SqfliteLocalStorageAdapter(database: db);
          adapter.watchPendingCount().listen(
                (_) {},
                onDone: () => storageStreamClosed = true,
              );
          return adapter;
        },
        createConnectivityProvider: _ThrowingConnectivity.new,
        initializeFirestore: _fakeFirestore,
      );

      final startFuture = initializer.start();

      // Wait until startup failure cleanup reaches db.close().
      await closeEntered.future;

      var d1Completed = false;
      final d1 = initializer.dispose().then((_) {
        d1Completed = true;
      });

      // d1 must wait for the gated cleanup to finish.
      await Future<void>.delayed(Duration.zero);
      expect(d1Completed, isFalse);

      // Also capture raw dispose() future before and after release.
      final d2 = initializer.dispose();
      final d3 = initializer.dispose();
      expect(identical(d2, d3), isTrue);

      closeGate.complete();

      await expectLater(startFuture, throwsA(isA<FormatException>()));
      await Future.wait([d1, d2, d3]);

      // Subsequent dispose() still shares the exact same Future.
      final d4 = initializer.dispose();
      expect(identical(d2, d4), isTrue);

      expect(d1Completed, isTrue);
      expect(dbCloseCount, 1);
      expect(storageStreamClosed, isTrue);
      expect(realDb.isOpen, isFalse);
      expect(() => initializer.appState, throwsStateError);
    });
  });
}

/// Returns a fresh fake Firestore instance for tests that do not inspect it.
Future<FirebaseFirestore> _fakeFirestore() async => FakeFirebaseFirestore();

final class _AlwaysOffline implements ConnectivityProvider {
  @override
  Future<bool> get isConnected => Future.value(false);

  @override
  Stream<bool> get onConnectivityChanged => const Stream.empty();
}

final class _AlwaysOnline implements ConnectivityProvider {
  @override
  Future<bool> get isConnected => Future.value(true);

  @override
  Stream<bool> get onConnectivityChanged => const Stream.empty();
}

final class _ThrowingConnectivity implements ConnectivityProvider {
  @override
  Future<bool> get isConnected =>
      Future.error(const FormatException('connectivity probe failed'));

  @override
  Stream<bool> get onConnectivityChanged => const Stream.empty();
}

final class _GatedConnectivity implements ConnectivityProvider {
  _GatedConnectivity({required Future<bool> Function() onIsConnected})
      : _onIsConnected = onIsConnected;

  final Future<bool> Function() _onIsConnected;

  @override
  Future<bool> get isConnected => _onIsConnected();

  @override
  Stream<bool> get onConnectivityChanged => const Stream.empty();
}

/// Delegating [Database] that can gate the first [execute] call or [close]
/// on a Future so tests can deterministically pause inside
/// `ensureInitialized()` or cleanup.
final class _GatedExecuteDatabase implements Database {
  _GatedExecuteDatabase(
    this._inner, {
    Future<void> Function()? onFirstExecute,
    Future<void> Function()? onClose,
  })  : _onFirstExecute = onFirstExecute,
        _onClose = onClose;

  final Database _inner;
  final Future<void> Function()? _onFirstExecute;
  final Future<void> Function()? _onClose;
  bool _gated = false;

  @override
  Future<void> execute(String sql, [List<Object?>? arguments]) async {
    if (!_gated && _onFirstExecute != null) {
      _gated = true;
      await _onFirstExecute();
    }
    return _inner.execute(sql, arguments);
  }

  @override
  Future<List<Map<String, Object?>>> rawQuery(
    String sql, [
    List<Object?>? arguments,
  ]) =>
      _inner.rawQuery(sql, arguments);

  @override
  Future<int> rawUpdate(
    String sql, [
    List<Object?>? arguments,
  ]) =>
      _inner.rawUpdate(sql, arguments);

  @override
  bool get isOpen => _inner.isOpen;

  @override
  Future<void> close() async {
    if (_onClose != null) {
      await _onClose();
    }
    return _inner.close();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
