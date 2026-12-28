# flutter_attachment_flow

![Flutter](https://img.shields.io/badge/Flutter-3.50%2B-02569B?logo=flutter&logoColor=white) ![Dart](https://img.shields.io/badge/Dart-3.14%2B-0175C2?logo=dart&logoColor=white) ![MIT License](https://img.shields.io/badge/License-MIT-green)

**Let users attach the right file, review it, and send it safely in your Flutter app.**

Build a job application, photo uploader, chat, expense form or any screen that needs attachments without writing the same picker, validation, preview, upload and recovery code again. Use the built-in UI or your own design. No Firebase or server is needed for selection and validation.

[Quick start](#quick-start) · [Screenshots](#screenshots) · [Features](#features) · [Upload](#upload-to-your-own-api) · [Recovery](#recover-an-interrupted-draft) · [Platform support](#platform-support) · [Examples](#run-the-examples)

> **Version 0.1.0** — initial core release.

## Screenshots

| Dashboard | Dark mode | Job application |
| :---: | :---: | :---: |
| <img src="https://raw.githubusercontent.com/dixit9232/flutter-attachment-flow-assets/c939653151db73935b210b753d4138b01d88e583/dashboard.png" alt="Dashboard in light mode" width="220"> | <img src="https://raw.githubusercontent.com/dixit9232/flutter-attachment-flow-assets/c939653151db73935b210b753d4138b01d88e583/dashboard-dark.png" alt="Studio dashboard in dark mode" width="220"> | <img src="https://raw.githubusercontent.com/dixit9232/flutter-attachment-flow-assets/c939653151db73935b210b753d4138b01d88e583/job-application.png" alt="Validated resume for a job application" width="220"> |

| Validation | Product photos | Chat |
| :---: | :---: | :---: |
| <img src="https://raw.githubusercontent.com/dixit9232/flutter-attachment-flow-assets/c939653151db73935b210b753d4138b01d88e583/validation-error.png" alt="Invalid file validation feedback" width="220"> | <img src="https://raw.githubusercontent.com/dixit9232/flutter-attachment-flow-assets/c939653151db73935b210b753d4138b01d88e583/product-photos.png" alt="E-commerce sample photo compressed and ready" width="220"> | <img src="https://raw.githubusercontent.com/dixit9232/flutter-attachment-flow-assets/c939653151db73935b210b753d4138b01d88e583/chat-attachment.png" alt="Chat document attachment ready" width="220"> |

| Expense claim | Draft recovery | Upload lab |
| :---: | :---: | :---: |
| <img src="https://raw.githubusercontent.com/dixit9232/flutter-attachment-flow-assets/c939653151db73935b210b753d4138b01d88e583/expense-receipt.png" alt="Receipt attachment validated" width="220"> | <img src="https://raw.githubusercontent.com/dixit9232/flutter-attachment-flow-assets/c939653151db73935b210b753d4138b01d88e583/draft-recovery.png" alt="Draft metadata recovery review" width="220"> | <img src="https://raw.githubusercontent.com/dixit9232/flutter-attachment-flow-assets/c939653151db73935b210b753d4138b01d88e583/upload-lab.png" alt="Attachment queue and upload lab" width="220"> |

These are actual Flutter-rendered captures of the included Attachment Studio example using synthetic demo files, in a 390 × 844 logical-pixel mobile viewport. They are not design mockups or physical-phone screenshots. Upload examples use a mock transport and do not send personal files to a real server. [View all screenshots](https://github.com/dixit9232/flutter-attachment-flow-assets). The nine originals are also bundled in doc/images/ and declared in pubspec.yaml for the pub.dev screenshot carousel.

## Features

| What you need | What the package does |
| --- | --- |
| Pick files | Camera on Android/iOS, gallery and documents through platform pickers; injectable picker for custom sources |
| Accept only valid files | Limit count, individual and total size, extensions, MIME types and duplicates; check file signatures for supported types |
| Preview and manage | See attachment status, preview supported images, replace, remove, reorder and clear files |
| Compress images | Optional resize/re-encode to JPEG, PNG or WebP with bounded input, dimensions and attempts; keeps the original file untouched |
| Upload | Opt-in adapter, bounded queue, cancellation, progress where supported, explicit retry and failure states |
| Resume a draft | Save metadata, inspect a previous session, explicitly reselect or discard files; no automatic upload replay |
| Match your design | List, grid and horizontal layouts, custom tiles, source menu, empty state, preview, labels and styling |
| Use in a form | Required attachments, validation feedback and optional requirement that every item be uploaded |

## Install

Requires **Flutter 3.50+** and **Dart 3.14+**. Supports Android, iOS, web, Windows, macOS and Linux; source and upload capabilities vary by platform.

For a published version:

```sh
flutter pub add flutter_attachment_flow
flutter pub add material_ui
```

For local development, use the package checkout in your app's pubspec.yaml:

```yaml
dependencies:
  flutter_attachment_flow:
    path: ../flutter_attachment_flow
  material_ui: ^1.14.0
```

Run flutter pub get. The quick start uses material_ui (the Material UI library for this Flutter SDK). Native pickers may require platform setup; see the platform instructions below.

## Quick start

This complete receipt form lets the user add PDF or image files; Continue only succeeds after at least one valid attachment is ready. It does not upload anything to a server. Paste it into your app's lib/main.dart or run the included quick_start.dart in example/lib/.

```dart
import 'package:material_ui/material_ui.dart';
import 'package:flutter_attachment_flow/flutter_attachment_flow.dart';

void main() => runApp(const QuickStartApp());

class QuickStartApp extends StatelessWidget {
  const QuickStartApp({super.key});

  @override
  Widget build(BuildContext context) =>
      const MaterialApp(debugShowCheckedModeBanner: false, home: ReceiptPage());
}

class ReceiptPage extends StatefulWidget {
  const ReceiptPage({super.key});

  @override
  State<ReceiptPage> createState() => _ReceiptPageState();
}

class _ReceiptPageState extends State<ReceiptPage> {
  final _form = GlobalKey<FormState>();
  final _attachments = AttachmentFlowController(
    picker: NativeAttachmentPicker(),
    config: AttachmentFlowConfig(
      maxAttachments: 3,
      maxFileSize: 5 * 1024 * 1024,
      allowedExtensions: ['pdf', 'jpg', 'jpeg', 'png'],
      allowedMimeTypes: ['application/pdf', 'image/jpeg', 'image/png'],
    ),
  );

  @override
  void dispose() {
    _attachments.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Submit a receipt')),
    body: SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Form(
          key: _form,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text('Add a PDF or photo (up to 5 MiB each).'),
              const SizedBox(height: 12),
              AttachmentFlowFormField(
                controller: _attachments,
                minAttachments: 1,
              ),
              const SizedBox(height: 16),
              FilledButton(
                onPressed: () {
                  if (!_form.currentState!.validate()) return;
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('Attachments are ready!')),
                  );
                },
                child: const Text('Continue'),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}
```

**How it works**

1. The controller stores the attachments and checks their state. Create it once in your screen's State, not inside build().
2. NativeAttachmentPicker presents the supported system pickers. A cancelled picker leaves the existing attachments unchanged.
3. AttachmentFlowFormField watches the controller and displays validation errors. A form can require one or more valid files.
4. Dispose the controller when the screen is removed. The widget never owns the controller.

## Configure validation

All size limits are in bytes. A 5 MiB limit is 5 × 1024 × 1024 bytes, not 5 bytes. You can use different rules for different screens or fields.

```dart
final rules = AttachmentFlowConfig(
  maxAttachments: 4,
  maxFileSize: 5 * 1024 * 1024,
  maxTotalSize: 15 * 1024 * 1024,
  allowedExtensions: ['pdf', 'png', 'jpg', 'jpeg'],
  allowedMimeTypes: ['application/pdf', 'image/png', 'image/jpeg'],
  allowDuplicates: false,
);
final controller = AttachmentFlowController(
  config: rules,
  picker: NativeAttachmentPicker(),
);
```

| Option | Default | What it means |
| --- | --- | --- |
| maxAttachments | 5 | Maximum number of items |
| minFileSize | 1 | Reject empty files |
| maxFileSize | 10 MiB | Maximum file size |
| maxTotalSize | No total limit | Optional combined-size limit |
| allowedExtensions / allowedMimeTypes | No allowlist | Restrict permitted formats |
| allowDuplicates | false | Reject duplicate content |

A file named invoice.pdf is not necessarily a PDF. The library checks supported file signatures and rejects mismatches; your server must still independently validate every uploaded file. Use stricter backend rules for sensitive or untrusted documents.

## Use your own layout and UI

Use this simple widget instead of a FormField when you don't need form validation. In the code below, controller is the screen-owned controller created above.

```dart
AttachmentFlow(
  controller: controller,
  layout: AttachmentFlowLayout.grid,
  labels: const AttachmentFlowLabels(
    add: 'Add a receipt',
    empty: 'No receipts yet',
    remove: 'Remove receipt',
  ),
  style: const AttachmentFlowStyle(borderRadius: 20, spacing: 12),
)
```

Choose list, grid or horizontal. Use readOnly to show existing files without editing. For advanced designs, tileBuilder receives the item and available actions; previewBuilder, emptyBuilder and sourceMenuBuilder can replace parts of the UI. An action may be null when the item can't perform it. For custom pickers, implement AttachmentPicker and report only the sources that actually work on the platform.

### Add a file from your code

For example, if your app already created a PDF as Uint8List pdfBytes, add it through the same normal validation path:

```dart
await controller.addAttachment(
  AttachmentFile.fromBytes(
    pdfBytes,
    name: 'invoice.pdf',
    mimeType: 'application/pdf',
  ),
);
```

Use AttachmentFile.fromXFile for a file already picked in your app. The controller can also remove an item by ID, reorder attachments by index, clear the list and expose the current items and validation issues. Never treat a filename or MIME declaration as proof that a file is safe.

## Compress product photos

Optional compression is off by default. This example reduces large product images before upload; it never overwrites the original. Configure these options when creating the controller.

```dart
final photos = AttachmentFlowController(
  picker: NativeAttachmentPicker(),
  config: AttachmentFlowConfig(
    maxAttachments: 6,
    allowedExtensions: ['jpg', 'jpeg', 'png', 'webp'],
  ),
  compressionOptions: CompressionOptions(
    enabled: true,
    maxWidth: 1280,
    maxHeight: 1280,
    quality: 82,
    targetMaxBytes: 800 * 1024,
    outputFormat: CompressionFormat.original,
  ),
);
```

The target size is best effort. Read the compression result and validation state instead of assuming every file became smaller. Animated images are not rewritten; very large or invalid inputs are rejected or handled according to your configured policy. Metadata removal occurs only when an image is freshly encoded without copying that metadata.

## Upload to your own API

No backend is required for picking files. To enable upload, supply an AttachmentUploadAdapter. The built-in REST adapter sends a multipart request to one exact HTTPS endpoint. This example assumes your server supports that contract. Replace the URL and use app-managed authentication; never hard-code a secret into a distributed Flutter app.

```dart
final uploader = RestAttachmentUploadAdapter(
  endpoint: Uri.parse('https://api.example.com/attachments'),
  fieldName: 'file',
  // Add authenticated request headers from your app if needed.
);
final flow = AttachmentFlowController(
  picker: NativeAttachmentPicker(),
  uploadAdapter: uploader,
  uploadConcurrency: 2,
);
// Later, after validation and a deliberate user action:
await flow.uploadAll();
// Wait for the requests to finish, then dispose the controller and adapter.
flow.dispose();
uploader.close();
```

The server should return a successful final 2xx response containing a confirmed identifier, for example:

```json
{"id":"attachment_123"}
```

An optional url may be returned. HTTP 202 or an invalid response does not confirm success. Add appropriate auth, authorization, quotas, content scanning and deletion on your own server. Set supportsIdempotency to true only if your backend actually honors an Idempotency-Key and can reconcile repeated operations.

The built-in UI exposes upload, cancellation and safe retry actions when an adapter is configured. Use AttachmentFlowFormField with requireUploaded: true to block continuing until all items are confirmed uploaded. Native REST supports byte progress; browser Fetch uses bounded buffering and indeterminate progress. Sending all bytes is not the same as receiving an upload receipt. If a connection drops after sending data, reconcile with your backend before repeating an uncertain write. Cancellation is best effort and does not imply remote deletion.

For cloud storage, the core package stays Firebase- and Supabase-independent. Separate unpublished adapter examples were tested with mocks, not real storage accounts. Integrate a custom adapter with your own authenticated storage policies; do not embed admin credentials.

## Recover an interrupted draft

Recovery is opt-in. A snapshot stores attachment metadata, not raw paths, file contents, tokens or remote URLs. The app is responsible for supplying a persistence store and using the correct per-user and per-draft scope. Native platforms can use FileAttachmentPersistenceStore with an absolute app-private directory. Use a separately implemented persistence store on web; MemoryAttachmentPersistenceStore is only for a single in-memory session.

```dart
final store = FileAttachmentPersistenceStore(
  directoryPath: appPrivateDirectoryPath,
  scope: 'expense_draft',
);
final manager = AttachmentRecoveryManager(
  store: store,
  discardCorruptSnapshots: false,
);
final draft = AttachmentFlowController(
  picker: NativeAttachmentPicker(),
  recoveryManager: manager,
);
final inspection = await draft.recovery!.inspect();
```

Here appPrivateDirectoryPath must be provided by the host app (for example with path_provider on native Flutter). Review the typed inspection outcome before allowing upload. Show the saved records to the user, explicitly reselect each file through resolveRecord or remove it with discardRecord. Revalidate replacements; matching a name or size is not proof of identity. Confirm uncertain remote operations with your backend, then activate the reviewed draft and await flushRecovery(). Handle failed writes and explicitly confirm before discarding corrupted or unsupported snapshots. Flush before disposal. The package never automatically retries an uncertain upload.

The Expense Claim example demonstrates this flow with a metadata-only native draft and explicit file reselection. The Upload Lab shows interrupted operations.

### Android: picker result after process death

Android may kill your app while the system camera or gallery picker is open. In your own app, remember the intended workflow/field and source before opening the picker; at startup, wait for focus, call NativeAttachmentPicker.recoverLostImages() once, and add any returned files to the original controller through normal validation. Do not automatically send recovered files. The Attachment Studio example includes a tested implementation.

## Platform support

| Target | Example runtime evidence | Notes |
| --- | --- | --- |
| Android | Physical Android 14 device: 9/9 integration checks; Android 17 emulator earlier | Camera, gallery, documents; native image-picker recovery |
| iOS | iOS simulator integration passed | Configure camera/photo purpose strings; no physical iPhone verification |
| Web | Chrome release build and ChromeDriver integration passed | Gallery/document picker; no native camera option; browser constraints, CORS and indeterminate REST progress |
| Windows | Desktop build and integration passed | System file selection; native camera not offered |
| macOS | Desktop build and integration passed | Configure sandboxed user-selected file access |
| Linux | Desktop build and integration passed | System file selection; native camera not offered |

On iOS, add meaningful NSPhotoLibraryUsageDescription and NSCameraUsageDescription strings to your host app's Info.plist if exposing those features. For a sandboxed macOS app, grant the user-selected file read entitlement as required by file_selector. On Android the default system pickers can avoid broad storage permissions; do not request unrelated permissions. See the [image_picker](https://pub.dev/packages/image_picker) and [file_selector](https://pub.dev/packages/file_selector) documentation for each platform.

Drop and remote sources require an application-provided integration; the native picker does not claim desktop drag-and-drop or arbitrary URL fetching.

## Run the examples

The included Attachment Studio is a separate Flutter app, not a backend service. It uses small synthetic sample files and a mock transport so you can try each flow without credentials.

```sh
flutter pub get
cd example
flutter pub get
flutter run
```

To run the smallest working receipt-form example instead:

```sh
cd example
flutter run -t lib/quick_start.dart
```

| Workflow | Try it |
| --- | --- |
| Job application | Attach a resume, cover letter and photo; submit only valid required files |
| Product photos | Add, compress, reorder, replace, remove and upload sample images |
| Chat | Try documents and images; test failed upload and explicit retry |
| Expense claim | Save draft metadata, reopen the recovery review and reselect the receipt |
| Upload lab | Observe bounded upload queue, cancellation, temporary failure and uncertain outcomes |

## Troubleshooting

| Problem | What to check |
| --- | --- |
| Add button shows no sources | Configure a picker that supports your target platform and check its permissions |
| File is invalid | Review the item's issue; check file size, actual format and configured limits |
| Camera image is too large | Use a practical file limit or explicit compression, then verify the processed result |
| Upload progress stalls | Wait for the final backend receipt; use the server response and inspect queue status |
| Upload fails or is interrupted | Retry only safe failures. Reconcile unknown outcomes with your backend first |
| Draft opens with no file bytes | This is expected: metadata only. Ask the user to reselect or discard |
| iOS/macOS picker fails | Check native usage strings/entitlements and plugin setup |

## Quality and safety

The library has been tested on six target environments, with 93.98% core coverage and 86.31% conservative whole-library coverage in GitHub Actions. The physical Android retest passed all nine integration checks and the three targeted fixes (picker process death, cold restart draft recovery and OEM camera capture). Physical iOS and live optional cloud providers are not claimed as verified.

Treat uploaded data as untrusted. Verify content and permissions on the server; limit sizes and processing time, and use an exact trusted HTTPS endpoint. Don't log attachment content, credentials or raw file paths. Do not use medical, financial or identity documents in demo screenshots. All screenshots here use synthetic files.

## Support and license

Maintained by [Dixit Pambhar](https://github.com/dixit9232) · [Portfolio](https://dixit-pambhar.vercel.app/) · MIT License (included in the package) · Changelog in CHANGELOG.md.

If this package saves you development time, you can support its maintenance.

[![Buy Me a Coffee](https://img.shields.io/badge/Buy%20Me%20a%20Coffee-FFDD00?logo=buymeacoffee&logoColor=black)](https://buymeacoffee.com/dixitpambhf)
