import 'package:attachment_flow_example/quick_start.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('quick start validates a required attachment', (tester) async {
    await tester.pumpWidget(const QuickStartApp());
    await tester.pumpAndSettle();
    expect(find.text('Submit a receipt'), findsOneWidget);
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    expect(find.text('Add the required attachments.'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
