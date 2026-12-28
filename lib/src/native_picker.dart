import 'package:cross_file/cross_file.dart';
import 'package:file_selector/file_selector.dart' as selector;
import 'package:flutter/foundation.dart';
import 'package:image_picker/image_picker.dart' as images;

import 'core.dart';

/// Native system picker bridge using official platform plugins. The host app
/// configures permissions and entitlements. Camera is offered on Android/iOS;
/// custom picker implementations can provide additional sources.
class NativeAttachmentPicker implements AttachmentPicker {
  /// Optional document type groups are convenience filters, not security
  /// boundaries. Include iOS uniformTypeIdentifiers (e.g. com.adobe.pdf).
  NativeAttachmentPicker({
    images.ImagePicker? imagePicker,
    List<selector.XTypeGroup> documentTypes = const [],
  }) : _images = imagePicker ?? images.ImagePicker(),
       documentTypes = List.unmodifiable(documentTypes);
  final images.ImagePicker _images;

  /// Platform document filters.
  final List<selector.XTypeGroup> documentTypes;
  bool get _mobileCamera =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);
  @override
  Set<AttachmentSource> get supportedSources => Set.unmodifiable({
    if (_mobileCamera) AttachmentSource.camera,
    AttachmentSource.gallery,
    AttachmentSource.documents,
  });
  @override
  Future<List<AttachmentFile>?> pick(
    AttachmentSource source, {
    bool allowMultiple = true,
  }) async {
    if (!supportedSources.contains(source)) {
      throw UnsupportedError('Attachment source unavailable');
    }
    final List<XFile> chosen;
    switch (source) {
      case AttachmentSource.camera:
        final file = await _images.pickImage(source: images.ImageSource.camera);
        chosen = file == null ? [] : [file];
      case AttachmentSource.gallery:
        if (allowMultiple) {
          chosen = await _images.pickMultiImage();
        } else {
          final file = await _images.pickImage(
            source: images.ImageSource.gallery,
          );
          chosen = file == null ? [] : [file];
        }
      case AttachmentSource.documents:
        if (allowMultiple) {
          chosen = await selector.openFiles(acceptedTypeGroups: documentTypes);
        } else {
          final file = await selector.openFile(
            acceptedTypeGroups: documentTypes,
          );
          chosen = file == null ? [] : [file];
        }
      default:
        throw UnsupportedError('Attachment source unavailable');
    }
    return chosen.isEmpty
        ? null
        : [for (final file in chosen) AttachmentFile.fromXFile(file)];
  }

  /// Retrieve files after Android killed the app during a picker. Call once at
  /// startup; re-add through the controller for validation. Others return null.
  Future<List<AttachmentFile>?> recoverLostImages() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return null;
    final response = await _images.retrieveLostData();
    if (response.exception != null) throw response.exception!;
    final files =
        response.files ?? (response.file == null ? null : [response.file!]);
    if (files == null || files.isEmpty) return null;
    return [for (final file in files) AttachmentFile.fromXFile(file)];
  }
}
