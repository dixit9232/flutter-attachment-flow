/// Backend-independent attachment lifecycle tools for Flutter apps.
library;

export 'src/core.dart';
export 'src/widgets.dart';
export 'src/native_picker.dart';
export 'src/upload.dart';
export 'src/rest_upload.dart';
export 'src/compression.dart'
    show
        AttachmentCompressor,
        DartImageCompressor,
        CompressionOptions,
        CompressionResult,
        CompressionOutcome,
        CompressionFormat;
export 'src/recovery.dart';
export 'src/recovery_file_store.dart';

export 'src/recovery_checkpoint.dart';
