import 'dart:async';

import 'package:local_remote_synchronization/local_remote_synchronization.dart';

Future<void> main() async {
  // These in-memory adapters keep this example dependency-free.
  // Replace them with a durable local adapter and a real remote adapter
  // in your application.
  final localStorage = MemoryLocalStorageAdapter();
  final connectivity = MemoryConnectivityProvider();
  final remote = LoggingRemoteSyncAdapter();

  final engine = SyncEngine(
    localStorage: localStorage,
    remoteSync: remote,
    connectivity: connectivity,
    config: SyncEngineConfig(syncOnStart: false),
  );

  // In a real app, perform the domain write and enqueue the mutation
  // in the same transaction using your local database adapter.
  await localStorage.runInTransaction((outbox) {
    return outbox.enqueue(
      LocalMutation(
        entityType: 'tasks',
        entityId: 'task-1',
        type: SyncOperationType.create,
        payload: const <String, dynamic>{
          'title': 'Read the synchronization guide',
          'completed': false,
        },
      ),
    );
  });

  // Start connectivity monitoring, then manually run one sync cycle.
  await engine.start();
  final report = await engine.syncNow();

  print('Synchronized: ${report.succeeded}');
  print('Cycle successful: ${report.isSuccess}');

  await engine.dispose();
  await localStorage.dispose();
  await connectivity.dispose();
}

/// A minimal in-memory implementation for this runnable example only.
/// It is not durable and should not be used as production storage.
final class MemoryLocalStorageAdapter implements LocalStorageAdapter {
  final List<SyncOperation> _operations = <SyncOperation>[];
  final StreamController<int> _pendingCountController =
      StreamController<int>.broadcast();
  int _nextId = 0;

  @override
  Future<T> runInTransaction<T>(
    Future<T> Function(OutboxWriter outbox) action,
  ) {
    return action(_MemoryOutboxWriter(this));
  }

  @override
  Future<int> recoverInFlightOperations() async {
    var recovered = 0;
    for (var index = 0; index < _operations.length; index++) {
      final operation = _operations[index];
      if (operation.status == SyncOperationStatus.inFlight) {
        _operations[index] = operation.copyWith(
          status: SyncOperationStatus.pending,
        );
        recovered++;
      }
    }
    _emitPendingCount();
    return recovered;
  }

  @override
  Future<List<SyncOperation>> fetchEligibleOperations({
    required DateTime now,
    required int limit,
    bool preservePerEntityOrder = true,
  }) async {
    final sorted = List<SyncOperation>.of(_operations)
      ..sort(_compareOperations);

    final eligible = sorted
        .where((operation) {
          final isDue = operation.status == SyncOperationStatus.pending ||
              (operation.status == SyncOperationStatus.failed &&
                  operation.nextRetryAt != null &&
                  !operation.nextRetryAt!.isAfter(now));
          if (!isDue) return false;

          if (!preservePerEntityOrder) return true;

          return !sorted.any((earlier) =>
              earlier.entityType == operation.entityType &&
              earlier.entityId == operation.entityId &&
              _compareOperations(earlier, operation) < 0 &&
              earlier.status != SyncOperationStatus.succeeded);
        })
        .take(limit)
        .toList();

    return eligible;
  }

  @override
  Future<void> markInFlight(String operationId) async {
    _replace(
      operationId,
      (operation) => operation.copyWith(
        status: SyncOperationStatus.inFlight,
      ),
    );
    _emitPendingCount();
  }

  @override
  Future<void> markSucceeded(String operationId) async {
    _operations.removeWhere((item) => item.operationId == operationId);
    _emitPendingCount();
  }

  @override
  Future<void> markFailed(
    String operationId, {
    required int attemptCount,
    required DateTime nextRetryAt,
    required SyncError error,
  }) async {
    _replace(
      operationId,
      (operation) => operation.copyWith(
        status: SyncOperationStatus.failed,
        attemptCount: attemptCount,
        nextRetryAt: nextRetryAt,
        lastError: error,
      ),
    );
    _emitPendingCount();
  }

  @override
  Future<void> markDeadLetter(
    String operationId, {
    required int attemptCount,
    required SyncError error,
  }) async {
    _replace(
      operationId,
      (operation) => operation.copyWith(
        status: SyncOperationStatus.deadLetter,
        attemptCount: attemptCount,
        lastError: error,
      ),
    );
    _emitPendingCount();
  }

  @override
  Stream<int> watchPendingCount() async* {
    yield _operations.length;
    yield* _pendingCountController.stream;
  }

  void _replace(
    String operationId,
    SyncOperation Function(SyncOperation) update,
  ) {
    final index =
        _operations.indexWhere((item) => item.operationId == operationId);
    if (index == -1) {
      throw StateError('Unknown operation: $operationId');
    }
    _operations[index] = update(_operations[index]);
  }

  void _emitPendingCount() {
    if (!_pendingCountController.isClosed) {
      _pendingCountController.add(_operations.length);
    }
  }

  Future<void> dispose() => _pendingCountController.close();

  static int _compareOperations(SyncOperation a, SyncOperation b) {
    final sequenceComparison =
        (a.sequenceNumber ?? 0).compareTo(b.sequenceNumber ?? 0);
    if (sequenceComparison != 0) return sequenceComparison;

    final createdComparison = a.createdAt.compareTo(b.createdAt);
    if (createdComparison != 0) return createdComparison;

    return a.operationId.compareTo(b.operationId);
  }
}

final class _MemoryOutboxWriter implements OutboxWriter {
  _MemoryOutboxWriter(this._storage);

  final MemoryLocalStorageAdapter _storage;

  @override
  Future<SyncOperation> enqueue(LocalMutation mutation) async {
    final operation = SyncOperation.fromMutation(
      mutation,
      operationId: 'memory-${++_storage._nextId}',
    );
    _storage._operations.add(operation);
    _storage._emitPendingCount();
    return operation;
  }
}

/// A successful remote adapter that logs the operation instead of making
/// a network request.
final class LoggingRemoteSyncAdapter implements RemoteSyncAdapter {
  @override
  Future<SyncResult> push(SyncOperation operation) async {
    print(
      'Pushing ${operation.entityType}/${operation.entityId}: '
      '${operation.payload}',
    );
    return SyncSuccess(
      operationId: operation.operationId,
      remoteVersion: 'example-v1',
    );
  }
}

final class MemoryConnectivityProvider implements ConnectivityProvider {
  final StreamController<bool> _controller = StreamController<bool>.broadcast();

  @override
  Future<bool> get isConnected async => true;

  @override
  Stream<bool> get onConnectivityChanged => _controller.stream;

  Future<void> dispose() => _controller.close();
}
