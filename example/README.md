# Attachment Studio example

This runnable Flutter app demonstrates job applications, product photos, chat attachments, expense receipts and an upload queue lab. All sample data is synthetic and the mock upload transport requires no backend or credentials.

## Run

From the package root:

```sh
flutter pub get
cd example
flutter pub get
flutter run
```

Open a workflow on the dashboard. The product photo flow demonstrates compression and reordering; Chat demonstrates source selection and safe retry; Expense Claim demonstrates metadata-only draft recovery with explicit file reselection. The Upload Lab includes a simulated interrupted connection. None of the mock upload operations sends real files to a service.

For the minimal required receipt form, run:

```sh
flutter run -t lib/quick_start.dart
```

Use the camera/gallery/documents picker where supported, or use the synthetic sample buttons in Attachment Studio. Configure platform permissions and entitlements in your own app as documented in the package README. Test with files you have permission to use.

```sh
flutter analyze --fatal-infos --fatal-warnings
flutter test
```
