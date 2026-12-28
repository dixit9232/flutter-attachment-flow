part of 'core.dart';

class _UploadJob {
  _UploadJob(this.id, this.generation, this.operationId, this.attempt);
  final String id;
  final int generation;
  final String operationId;
  int attempt;
  int runs = 0;
  final Stopwatch elapsed = Stopwatch()..start();
  final Completer<AttachmentItem?> completion = Completer<AttachmentItem?>();
  final UploadCancellation cancellation = UploadCancellation();
  Timer? timer;
  bool active = false;
  bool dispatched = false;
  bool awaiting = false;
}

class _UploadQueue {
  _UploadQueue(this.controller);
  final AttachmentFlowController controller;
  final Map<String, _UploadJob> _jobs = {};
  final List<_UploadJob> _waiting = [];
  final Map<String, DateTime> _retryNotBefore = {};
  int _active = 0;
  AttachmentUploadAdapter? get _adapter => controller.uploadAdapter;
  AttachmentItem? _item(String id) {
    final index = controller._index(id);
    return index < 0 ? null : controller._items[index];
  }

  bool _current(_UploadJob job) =>
      identical(_jobs[job.id], job) &&
      controller._current(job.id, job.generation);
  bool _set(_UploadJob job, AttachmentItem item) =>
      _current(job) && controller._set(item, job.generation) && _current(job);
  Future<AttachmentItem?> enqueue(String id, {bool retry = false}) {
    if (controller._disposed || _adapter == null) return Future.value(null);
    final existing = _jobs[id];
    if (existing != null) return existing.completion.future;
    final item = _item(id);
    if (item == null || item.file == null) return Future.value(null);
    final retryable =
        item.status == AttachmentStatus.failed ||
        item.status == AttachmentStatus.cancelled;
    if (item.status != AttachmentStatus.ready && !(retry && retryable)) {
      return Future.value(null);
    }
    final failure = item.uploadFailure;
    final earliest = _retryNotBefore[id];
    if (retryable && earliest != null && DateTime.now().isBefore(earliest)) {
      return Future.value(item);
    }
    if (retryable &&
        (failure?.outcomeUnknown ?? true) &&
        !(_adapter!.supportsIdempotency)) {
      return Future.value(item);
    }
    final generation = controller._generations[id];
    if (generation == null) return Future.value(null);
    final key =
        item.uploadOperationId ??
        List.generate(
          16,
          (_) => math.Random.secure()
              .nextInt(256)
              .toRadixString(16)
              .padLeft(2, '0'),
        ).join();
    final job = _UploadJob(id, generation, key, item.uploadAttempt);
    _jobs[id] = job;
    _waiting.add(job);
    if (_set(
      job,
      item.copyWith(
        status: AttachmentStatus.queued,
        uploadOperationId: key,
        clearUploadProgress: true,
        clearUploadFailure: true,
      ),
    )) {
      _pump();
    }
    return job.completion.future;
  }

  Future<Uint8List> _snapshot(
    AttachmentItem item,
    UploadCancellation cancellation,
  ) async {
    if (item.size > controller.uploadSnapshotMaxBytes) {
      throw const UploadFailure(
        kind: UploadFailureKind.tooLarge,
        message: 'Attachment exceeds the upload snapshot limit.',
      );
    }
    final bytes = BytesBuilder(copy: true);
    StreamIterator<List<int>>? iterator;
    try {
      cancellation.throwIfCancelled();
      iterator = StreamIterator(item.file!.openRead());
      while (await Future.any<bool>([
        iterator.moveNext().timeout(const Duration(seconds: 30)),
        cancellation.whenCancelled.then((_) => false),
      ])) {
        cancellation.throwIfCancelled();
        final chunk = iterator.current;
        if (chunk.length > item.size - bytes.length) {
          throw const UploadFailure(
            kind: UploadFailureKind.validation,
            message: 'Attachment changed after validation.',
          );
        }
        bytes.add(chunk);
      }
      cancellation.throwIfCancelled();
      final snapshot = bytes.takeBytes();
      if (snapshot.length != item.size ||
          item.fingerprint == null ||
          sha256.convert(snapshot).toString() != item.fingerprint) {
        throw const UploadFailure(
          kind: UploadFailureKind.validation,
          message: 'Attachment changed after validation. Select it again.',
        );
      }
      return snapshot;
    } on UploadFailure {
      rethrow;
    } on TimeoutException {
      throw const UploadFailure(
        kind: UploadFailureKind.timeout,
        message: 'Attachment read timed out.',
      );
    } catch (_) {
      throw const UploadFailure(
        kind: UploadFailureKind.validation,
        message: 'Attachment could not be read.',
      );
    } finally {
      if (iterator != null) {
        unawaited(iterator.cancel().catchError((Object _) {}));
      }
    }
  }

  void _pump() {
    if (controller._disposed) return;
    while (_active < controller.uploadConcurrency && _waiting.isNotEmpty) {
      final job = _waiting.removeAt(0);
      if (!_current(job) || job.cancellation.isCancelled) continue;
      _active++;
      job.active = true;
      unawaited(_run(job));
    }
  }

  Future<void> _run(_UploadJob job) async {
    UploadFailure? failure;
    try {
      final item = _item(job.id);
      if (item == null || !_current(job)) return;
      job.runs++;
      job.attempt++;
      if (!_set(
        job,
        item.copyWith(
          status: AttachmentStatus.uploading,
          uploadAttempt: job.attempt,
          clearUploadFailure: true,
          clearUploadProgress: true,
        ),
      )) {
        return;
      }
      job.cancellation.throwIfCancelled();
      final snapshot = await _snapshot(item, job.cancellation);
      if (!_current(job)) return;
      job.cancellation.throwIfCancelled();
      Stream<List<int>> bounded() async* {
        for (var offset = 0; offset < snapshot.length; offset += 65536) {
          job.cancellation.throwIfCancelled();
          yield Uint8List.fromList(
            Uint8List.sublistView(
              snapshot,
              offset,
              math.min(offset + 65536, snapshot.length),
            ),
          );
        }
      }

      if (controller.recovery != null) {
        final saved = await controller._persistRecovery();
        if (!_current(job)) return;
        job.cancellation.throwIfCancelled();
        if (!saved) {
          throw UploadFailure(
            kind: UploadFailureKind.validation,
            message:
                'Recovery checkpoint unavailable. Review recovery and retry.',
            retryable: true,
          );
        }
      }
      job.dispatched = true;
      final attempt = job.attempt;
      final result = await _adapter!.upload(
        UploadRequest(
          attachmentId: job.id,
          operationId: job.operationId,
          filename: item.safeName,
          attempt: attempt,
          length: item.size,
          mimeType: item.mimeType,
          openRead: bounded,
        ),
        job.cancellation,
        (progress) {
          if (!_current(job) ||
              !job.active ||
              job.attempt != attempt ||
              job.cancellation.isCancelled ||
              !_adapter!.supportsProgress) {
            return;
          }
          final current = _item(job.id)!;
          final previous = current.uploadProgress;
          final total = progress.total;
          if (progress.sent < 0 ||
              (total != null && (total <= 0 || progress.sent > total)) ||
              (previous != null &&
                  (progress.sent < previous.sent ||
                      (previous.total != null && previous.total != total)))) {
            return;
          }
          _set(job, current.copyWith(uploadProgress: progress));
        },
      );
      if (job.cancellation.isCancelled) {
        throw const UploadFailure(
          kind: UploadFailureKind.cancelled,
          message: 'Upload cancelled; remote outcome may be unknown.',
          outcomeUnknown: true,
        );
      }
      if (!isValidUploadResult(result)) {
        throw const UploadFailure(
          kind: UploadFailureKind.invalidResponse,
          message: 'Invalid remote result.',
          outcomeUnknown: true,
        );
      }
      if (_current(job)) {
        final current = _item(job.id)!;
        _set(
          job,
          current.copyWith(
            status: AttachmentStatus.uploaded,
            remoteId: result.remoteId,
            remoteUrl: result.remoteUrl,
            clearUploadFailure: true,
          ),
        );
      }
    } on UploadFailure catch (error) {
      failure = error;
    } catch (_) {
      failure = const UploadFailure(
        kind: UploadFailureKind.unknown,
        message: 'Upload failed; server outcome is unknown.',
        outcomeUnknown: true,
      );
    } finally {
      job.active = false;
      _active--;
      if (_current(job)) {
        if (job.cancellation.isCancelled) {
          final current = _item(job.id)!;
          _set(
            job,
            current.copyWith(
              status: AttachmentStatus.cancelled,
              uploadFailure: UploadFailure(
                kind: UploadFailureKind.cancelled,
                message: 'Cancelled; remote outcome may be unknown.',
                outcomeUnknown: job.dispatched,
              ),
            ),
          );
        } else if (failure != null) {
          final retryAfter = failure.retryAfter;
          if (retryAfter != null && retryAfter > Duration.zero) {
            _retryNotBefore[job.id] = DateTime.now().add(retryAfter);
          }
          final safe =
              failure.retryable &&
              (!failure.outcomeUnknown || _adapter!.supportsIdempotency);
          final int milliseconds =
              250 * (1 << (job.runs - 1)) + math.Random().nextInt(125);
          final hint = failure.retryAfter ?? Duration.zero;
          final local = Duration(milliseconds: milliseconds);
          final delay = hint > local ? hint : local;
          if (safe &&
              job.runs < controller.uploadMaxAttempts &&
              job.elapsed.elapsed + delay < const Duration(minutes: 2)) {
            final current = _item(job.id)!;
            job.awaiting = true;
            if (_set(
              job,
              current.copyWith(
                status: AttachmentStatus.queued,
                uploadFailure: failure,
                clearUploadProgress: true,
              ),
            )) {
              job.timer = Timer(delay, () {
                job.awaiting = false;
                if (_current(job) && !job.cancellation.isCancelled) {
                  _waiting.add(job);
                  _pump();
                }
              });
            }
          } else {
            final current = _item(job.id)!;
            _set(
              job,
              current.copyWith(
                status: AttachmentStatus.failed,
                uploadFailure: failure,
              ),
            );
          }
        }
        if (!job.awaiting) _finish(job);
      } else if (!job.completion.isCompleted) {
        job.completion.complete(null);
      }
      _pump();
    }
  }

  void _finish(_UploadJob job) {
    if (identical(_jobs[job.id], job)) _jobs.remove(job.id);
    if (!job.completion.isCompleted) {
      job.completion.complete(
        controller._current(job.id, job.generation) ? _item(job.id) : null,
      );
    }
  }

  void cancel(String id) {
    final job = _jobs[id];
    if (job == null ||
        !_current(job) ||
        (job.active && !_adapter!.supportsCancellation)) {
      return;
    }
    job.cancellation.cancel();
    if (job.active) return;
    job.timer?.cancel();
    job.awaiting = false;
    _waiting.remove(job);
    final item = _item(id)!;
    _set(
      job,
      item.copyWith(
        status: AttachmentStatus.cancelled,
        uploadFailure: UploadFailure(
          kind: UploadFailureKind.cancelled,
          message: 'Upload cancelled.',
          outcomeUnknown: job.dispatched,
        ),
      ),
    );
    _finish(job);
    _pump();
  }

  void detach(String id) {
    _retryNotBefore.remove(id);
    final job = _jobs.remove(id);
    if (job == null) return;
    job.timer?.cancel();
    job.awaiting = false;
    job.cancellation.cancel();
    _waiting.remove(job);
    if (!job.completion.isCompleted) job.completion.complete(null);
  }

  void cancelAll() {
    for (final id in List<String>.of(_jobs.keys)) {
      cancel(id);
    }
  }

  void detachAll() {
    _retryNotBefore.clear();
    for (final id in List<String>.of(_jobs.keys)) {
      detach(id);
    }
  }
}
