import 'package:cross_file/cross_file.dart';
import 'package:file_selector_platform_interface/file_selector_platform_interface.dart'
    as docs;
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_attachment_flow/flutter_attachment_flow.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker_platform_interface/image_picker_platform_interface.dart'
    as images;

XFile _file(String name, {String mimeType = 'image/png'}) => XFile.fromData(
  Uint8List.fromList([1, 2, 3]),
  name: name,
  path: name,
  mimeType: mimeType,
);

class _ImageBackend extends images.ImagePickerPlatform {
  XFile? single;
  List<XFile> multiple = [];
  images.ImageSource? lastSource;
  PlatformException? pickError;
  int singleCalls = 0, multipleCalls = 0, recoveryCalls = 0;
  images.LostDataResponse lost = images.LostDataResponse.empty();
  @override
  Future<XFile?> getImageFromSource({
    required images.ImageSource source,
    images.ImagePickerOptions options = const images.ImagePickerOptions(),
  }) async {
    singleCalls++;
    lastSource = source;
    if (pickError != null) {
      throw pickError!;
    }
    return single;
  }

  @override
  Future<List<XFile>> getMultiImageWithOptions({
    images.MultiImagePickerOptions options =
        const images.MultiImagePickerOptions(),
  }) async {
    multipleCalls++;
    if (pickError != null) {
      throw pickError!;
    }
    return multiple;
  }

  @override
  Future<images.LostDataResponse> getLostData() async {
    recoveryCalls++;
    return lost;
  }
}

class _DocumentBackend extends docs.FileSelectorPlatform {
  XFile? single;
  List<XFile> multiple = [];
  List<docs.XTypeGroup>? lastFilters;
  PlatformException? pickError;
  int singleCalls = 0, multipleCalls = 0;
  @override
  Future<XFile?> openFile({
    List<docs.XTypeGroup>? acceptedTypeGroups,
    String? initialDirectory,
    String? confirmButtonText,
  }) async {
    singleCalls++;
    lastFilters = acceptedTypeGroups;
    if (pickError != null) {
      throw pickError!;
    }
    return single;
  }

  @override
  Future<List<XFile>> openFiles({
    List<docs.XTypeGroup>? acceptedTypeGroups,
    String? initialDirectory,
    String? confirmButtonText,
  }) async {
    multipleCalls++;
    lastFilters = acceptedTypeGroups;
    if (pickError != null) {
      throw pickError!;
    }
    return multiple;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _ImageBackend image;
  late _DocumentBackend document;
  late NativeAttachmentPicker picker;
  final originalImage = images.ImagePickerPlatform.instance;
  final originalDocument = docs.FileSelectorPlatform.instance;
  setUp(() {
    image = _ImageBackend();
    document = _DocumentBackend();
    images.ImagePickerPlatform.instance = image;
    docs.FileSelectorPlatform.instance = document;
    picker = NativeAttachmentPicker(
      documentTypes: const [
        docs.XTypeGroup(
          label: 'PDF',
          extensions: ['pdf'],
          uniformTypeIdentifiers: ['com.adobe.pdf'],
        ),
      ],
    );
  });
  tearDown(() {
    images.ImagePickerPlatform.instance = originalImage;
    docs.FileSelectorPlatform.instance = originalDocument;
    debugDefaultTargetPlatformOverride = null;
  });
  test(
    'camera dispatches single image on Android even with multiple enabled',
    () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      if (kIsWeb) {
        return;
      }
      image.single = _file('camera.png');
      final result = await picker.pick(AttachmentSource.camera);
      expect(result!.single.name, 'camera.png');
      expect(await result.single.readBytes(maxBytes: 10), [1, 2, 3]);
      expect(image.singleCalls, 1);
      expect(image.multipleCalls, 0);
      expect(image.lastSource, images.ImageSource.camera);
      image.single = null;
      expect(await picker.pick(AttachmentSource.camera), isNull);
    },
  );
  test('gallery distinguishes single, multiple and cancelled', () async {
    image.single = _file('single.png');
    image.multiple = [_file('one.png'), _file('two.png')];
    expect(
      (await picker.pick(
        AttachmentSource.gallery,
        allowMultiple: false,
      ))!.single.name,
      'single.png',
    );
    expect(image.lastSource, images.ImageSource.gallery);
    expect((await picker.pick(AttachmentSource.gallery))!.map((f) => f.name), [
      'one.png',
      'two.png',
    ]);
    expect(image.singleCalls, 1);
    expect(image.multipleCalls, 1);
    image.single = null;
    image.multiple = [];
    expect(await picker.pick(AttachmentSource.gallery), isNull);
    expect(
      await picker.pick(AttachmentSource.gallery, allowMultiple: false),
      isNull,
    );
  });
  test('document picker forwards filters and selection cardinality', () async {
    document.single = _file('invoice.pdf', mimeType: 'application/pdf');
    document.multiple = [
      document.single!,
      _file('receipt.pdf', mimeType: 'application/pdf'),
    ];
    final single = await picker.pick(
      AttachmentSource.documents,
      allowMultiple: false,
    );
    expect(single!.single.name, 'invoice.pdf');
    expect(single.single.declaredMimeType, 'application/pdf');
    expect(document.lastFilters!.single.extensions, ['pdf']);
    expect(
      (await picker.pick(AttachmentSource.documents))!.map((f) => f.name),
      ['invoice.pdf', 'receipt.pdf'],
    );
    expect(document.singleCalls, 1);
    expect(document.multipleCalls, 1);
    document.single = null;
    document.multiple = [];
    expect(
      await picker.pick(AttachmentSource.documents, allowMultiple: false),
      isNull,
    );
    expect(await picker.pick(AttachmentSource.documents), isNull);
  });
  test('unsupported sources fail without opening a fake picker', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    for (final source in [
      AttachmentSource.camera,
      AttachmentSource.drop,
      AttachmentSource.remote,
      AttachmentSource.programmatic,
    ]) {
      await expectLater(picker.pick(source), throwsUnsupportedError);
    }
    expect(image.singleCalls + image.multipleCalls, 0);
    expect(document.singleCalls + document.multipleCalls, 0);
  });
  test('native exceptions are propagated for controller translation', () async {
    final error = PlatformException(code: 'permission_denied');
    image.pickError = error;
    document.pickError = error;
    await expectLater(
      picker.pick(AttachmentSource.gallery),
      throwsA(same(error)),
    );
    await expectLater(
      picker.pick(AttachmentSource.documents),
      throwsA(same(error)),
    );
  });
  test(
    'Android recovers multiple and legacy single files, never duplicates them',
    () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      if (kIsWeb) {
        return;
      }
      final a = _file('a.png');
      final b = _file('b.png');
      image.lost = images.LostDataResponse(file: b, files: [a, b]);
      expect((await picker.recoverLostImages())!.map((f) => f.name), [
        'a.png',
        'b.png',
      ]);
      image.lost = images.LostDataResponse(file: a);
      expect((await picker.recoverLostImages())!.single.name, 'a.png');
      image.lost = images.LostDataResponse.empty();
      expect(await picker.recoverLostImages(), isNull);
      image.lost = images.LostDataResponse(files: []);
      expect(await picker.recoverLostImages(), isNull);
      expect(image.recoveryCalls, 4);
    },
  );
  test(
    'recovery propagates Android errors but never accesses non-Android backend',
    () async {
      final error = PlatformException(code: 'lost_data_error');
      image.lost = images.LostDataResponse(exception: error);
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      if (!kIsWeb) {
        await expectLater(picker.recoverLostImages(), throwsA(same(error)));
      }
      final previousCalls = image.recoveryCalls;
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      expect(await picker.recoverLostImages(), isNull);
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      expect(await picker.recoverLostImages(), isNull);
      expect(image.recoveryCalls, previousCalls);
    },
  );
}
