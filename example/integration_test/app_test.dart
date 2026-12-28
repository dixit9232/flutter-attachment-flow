import 'package:integration_test/integration_test.dart';

import 'package:attachment_flow_example/src/testing/workflow_tests.dart'
    as workflows;

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  workflows.registerWorkflowTests(narrowViewport: false);
}
