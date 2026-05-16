import 'package:flutter_test/flutter_test.dart';
import 'package:voice_agent/main.dart';

void main() {
  testWidgets('voice agent screen renders setup state', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(
      const GeminiVoiceAgentApp(startupError: 'Firebase not configured'),
    );

    expect(find.text('Gemini Live Voice Agent'), findsOneWidget);
    expect(
      find.text('Firebase is not configured yet. Run flutterfire configure.'),
      findsOneWidget,
    );
    expect(find.text('Start Talking'), findsOneWidget);
  });
}
