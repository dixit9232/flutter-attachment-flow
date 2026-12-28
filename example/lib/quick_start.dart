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
