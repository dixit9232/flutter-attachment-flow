import 'package:flutter_attachment_flow/flutter_attachment_flow.dart';
import 'package:shared_preferences/shared_preferences.dart';

enum DemoPickerTarget {
  jobResume('job'),
  jobCover('job'),
  jobPhoto('job'),
  shop('shop'),
  chat('chat'),
  expense('expense'),
  lab('lab');

  const DemoPickerTarget(this.workflow);

  final String workflow;
}

/// Remembers where Android's image picker result belongs if the app is killed.
/// The picker plugin owns the cached files. Only the destination and source
/// are persisted by the example.
class DemoPickerRecovery {
  static const _pendingKey = 'attachment_flow.pending_image_picker';
  final _preferences = SharedPreferencesAsync();
  final _picker = NativeAttachmentPicker();
  bool _picking = false;
  ({
    DemoPickerTarget target,
    AttachmentSource source,
    List<AttachmentFile> files,
  })?
  _recovered;

  DemoPickerBinding forTarget(DemoPickerTarget target) =>
      DemoPickerBinding._(this, target);

  Future<DemoPickerTarget?> recoverAtStartup() async {
    final pending = (await _preferences.getString(_pendingKey))?.split('/');
    final (target, source) = switch (pending) {
      [final targetName, final sourceName] => (
        DemoPickerTarget.values.asNameMap()[targetName],
        AttachmentSource.values.asNameMap()[sourceName],
      ),
      _ => (null, null),
    };
    if (target == null ||
        (source != AttachmentSource.camera &&
            source != AttachmentSource.gallery)) {
      await _picker.recoverLostImages();
      return null;
    }

    try {
      // Android dispatches the Activity result after recreation. The picker
      // copies the selected file on a worker before publishing the lost data.
      for (var attempt = 0; attempt < 20; attempt++) {
        final files = await _picker.recoverLostImages();
        if (files != null && files.isNotEmpty) {
          _recovered = (target: target, source: source!, files: files);
          return target;
        }
        await Future<void>.delayed(const Duration(milliseconds: 150));
      }
      return null;
    } finally {
      await _preferences.remove(_pendingKey);
    }
  }

  Future<void> restoreInto(
    DemoPickerTarget target,
    AttachmentFlowController controller,
  ) async {
    final recovered = _recovered;
    if (recovered == null || recovered.target != target) return;
    _recovered = null;
    for (final file in recovered.files.take(controller.config.maxAttachments)) {
      if (controller.isDisposed) return;
      await controller.addAttachment(file, source: recovered.source);
    }
  }

  Future<List<AttachmentFile>?> _pick(
    DemoPickerTarget target,
    AttachmentSource source, {
    required bool allowMultiple,
  }) async {
    if (source != AttachmentSource.camera &&
        source != AttachmentSource.gallery) {
      return _picker.pick(source, allowMultiple: allowMultiple);
    }
    if (_picking) return null;
    _picking = true;
    try {
      await _preferences.setString(
        _pendingKey,
        '${target.name}/${source.name}',
      );
      try {
        return await _picker.pick(source, allowMultiple: allowMultiple);
      } finally {
        await _preferences.remove(_pendingKey);
      }
    } finally {
      _picking = false;
    }
  }
}

class DemoPickerBinding implements AttachmentPicker {
  const DemoPickerBinding._(this._recovery, this._target);

  final DemoPickerRecovery _recovery;
  final DemoPickerTarget _target;

  Future<void> restoreInto(AttachmentFlowController controller) =>
      _recovery.restoreInto(_target, controller);

  @override
  Set<AttachmentSource> get supportedSources =>
      _recovery._picker.supportedSources;

  @override
  Future<List<AttachmentFile>?> pick(
    AttachmentSource source, {
    bool allowMultiple = true,
  }) => _recovery._pick(_target, source, allowMultiple: allowMultiple);
}
