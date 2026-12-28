import 'recovery.dart';

/// Lifecycle for explicit recovery review and durable metadata checkpoints.
enum AttachmentCheckpointState {
  uninspected,
  inspecting,
  reviewed,
  blocked,
  active,
  closed,
}

/// Opt-in serialized checkpoints. Never uploads or automatically replays work.
final class AttachmentCheckpointCoordinator {
  AttachmentCheckpointCoordinator({
    required AttachmentRecoveryManager manager,
    required Iterable<AttachmentRecoveryRecord> Function() records,
  }) : _manager = manager,
       // Preserve the public named parameter without exposing the callback.
       // ignore: prefer_initializing_formals
       _records = records {
    if (manager.discardCorruptSnapshots) {
      throw ArgumentError(
        'Checkpoint inspection requires discardCorruptSnapshots: false.',
      );
    }
  }
  final AttachmentRecoveryManager _manager;
  final Iterable<AttachmentRecoveryRecord> Function() _records;
  AttachmentCheckpointState _state = AttachmentCheckpointState.uninspected;
  AttachmentCheckpointState get state => _state;
  AttachmentRecoveryResult? _inspection;
  AttachmentRecoveryResult? get inspection => _inspection;
  List<AttachmentRecoveredRecord> _entries = const [];
  final Set<int> _resolved = {};
  Set<int> get unresolvedIndices => Set<int>.unmodifiable({
    for (var i = 0; i < _entries.length; i++)
      if (!_resolved.contains(i)) i,
  });
  bool _storageFailed = false;
  bool get storageFailed => _storageFailed;
  bool _reviewBusy = false;
  Future<void> _tail = Future<void>.value();
  int _epoch = 0;

  /// Inspect existing metadata without overwriting it. Expiry may be cleaned.
  Future<AttachmentRecoveryResult> inspect({
    AttachmentFileResolver? resolver,
  }) async {
    if (_state != AttachmentCheckpointState.uninspected &&
        _state != AttachmentCheckpointState.blocked) {
      throw StateError('Recovery is already inspected or active.');
    }
    final epoch = ++_epoch;
    _inspection = null;
    _entries = const [];
    _resolved.clear();
    _state = AttachmentCheckpointState.inspecting;
    try {
      final result = await _manager.restore(resolver: resolver);
      if (_epoch != epoch || _state == AttachmentCheckpointState.closed) {
        throw StateError('Recovery inspection invalidated.');
      }
      _inspection = result;
      _entries = List.unmodifiable(result.records);
      switch (result.outcome) {
        case AttachmentRecoveryOutcome.restored:
        case AttachmentRecoveryOutcome.noSnapshot:
        case AttachmentRecoveryOutcome.expired:
          _state = AttachmentCheckpointState.reviewed;
          _storageFailed = false;
        case AttachmentRecoveryOutcome.corrupt:
        case AttachmentRecoveryOutcome.unsupportedSchema:
          _state = AttachmentCheckpointState.blocked;
          _storageFailed = false;
        case AttachmentRecoveryOutcome.storeFailure:
          _state = AttachmentCheckpointState.blocked;
          _storageFailed = true;
      }
      return result;
    } catch (_) {
      if (_epoch == epoch && _state != AttachmentCheckpointState.closed) {
        _state = AttachmentCheckpointState.blocked;
        _storageFailed = true;
      }
      rethrow;
    }
  }

  void _requireReview(int index) {
    if (_state != AttachmentCheckpointState.reviewed || _reviewBusy) {
      throw StateError('Recovery is not ready for review.');
    }
    RangeError.checkValidIndex(index, _entries);
    if (_resolved.contains(index)) {
      throw StateError('Entry already reviewed.');
    }
  }

  /// Host must explicitly rebind a selected file through normal validation and
  /// independently reconcile any uncertain remote outcome. Equal length is not identity.
  Future<bool> resolveRecord(
    int index,
    Future<bool> Function(AttachmentRecoveredRecord) rebindAndReconcile,
  ) async {
    _requireReview(index);
    final epoch = _epoch;
    _reviewBusy = true;
    try {
      final accepted = await rebindAndReconcile(_entries[index]);
      if (_epoch != epoch || _state != AttachmentCheckpointState.reviewed) {
        return false;
      }
      if (accepted) {
        _resolved.add(index);
      }
      return accepted;
    } finally {
      _reviewBusy = false;
    }
  }

  /// Decline a recovered record explicitly. No write occurs until checkpoint.
  void discardRecord(int index) {
    _requireReview(index);
    _resolved.add(index);
  }

  /// Enable writing only once all entries have been reviewed.
  void activate() {
    if (_state != AttachmentCheckpointState.reviewed ||
        _reviewBusy ||
        unresolvedIndices.isNotEmpty) {
      throw StateError('Inspect and resolve every record before activation.');
    }
    _state = AttachmentCheckpointState.active;
  }

  /// Explicit destructive reset, including unsupported or corrupt snapshots.
  Future<void> discardAndActivate() async {
    if ((_state != AttachmentCheckpointState.reviewed &&
            _state != AttachmentCheckpointState.blocked) ||
        _reviewBusy) {
      throw StateError('Inspect before discarding.');
    }
    final epoch = ++_epoch;
    _state = AttachmentCheckpointState.inspecting;
    try {
      await _manager.clear();
      if (_epoch != epoch || _state == AttachmentCheckpointState.closed) {
        return;
      }
      _inspection = null;
      _entries = const [];
      _resolved.clear();
      _state = AttachmentCheckpointState.active;
      _storageFailed = false;
    } catch (_) {
      if (_epoch == epoch && _state != AttachmentCheckpointState.closed) {
        _state = AttachmentCheckpointState.blocked;
        _storageFailed = true;
      }
      rethrow;
    }
  }

  /// Capture metadata now and write in FIFO order; empty metadata deletes.
  Future<bool> checkpoint() {
    if (_state != AttachmentCheckpointState.active) {
      return Future<bool>.value(false);
    }
    final List<AttachmentRecoveryRecord> snapshot;
    try {
      snapshot = List<AttachmentRecoveryRecord>.unmodifiable(_records());
    } catch (_) {
      final failure = _tail.then((_) {
        _storageFailed = true;
        return false;
      });
      _tail = failure.then<void>((_) {});
      return failure;
    }
    final next = _tail.then((_) async {
      if (_state == AttachmentCheckpointState.closed) {
        return false;
      }
      try {
        if (snapshot.isEmpty) {
          await _manager.clear();
        } else {
          await _manager.save(snapshot);
        }
        _storageFailed = false;
        return true;
      } catch (_) {
        _storageFailed = true;
        return false;
      }
    });
    _tail = next.then<void>((_) {});
    return next;
  }

  /// Wait for already enqueued writes, not a hard-kill durability guarantee.
  Future<bool> flush() async {
    await _tail;
    return !_storageFailed;
  }

  /// Reject new writes; already-started storage calls may finish. Flush first.
  void close() {
    ++_epoch;
    _state = AttachmentCheckpointState.closed;
  }
}
