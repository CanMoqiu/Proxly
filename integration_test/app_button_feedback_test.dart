import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import '../test/widgets/app_buttons_test.dart' show verifyButtonFeedback;

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('button feedback on a device', verifyButtonFeedback);
}
