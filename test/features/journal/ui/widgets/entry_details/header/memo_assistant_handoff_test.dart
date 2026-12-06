import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lotti/classes/journal_entities.dart';
import 'package:lotti/features/design_system/theme/design_system_theme.dart';
import 'package:lotti/features/journal/ui/widgets/entry_details/header/memo_assistant_handoff.dart';
import 'package:mocktail/mocktail.dart';
import 'package:url_launcher_platform_interface/url_launcher_platform_interface.dart';

import '../../../../../../mocks/mocks.dart';
import '../../../../../../widget_test_utils.dart';

void main() {
  test('selects the newest nonempty transcript regardless of list order', () {
    AudioTranscript item(int day, String text) => AudioTranscript(
      created: DateTime.utc(2026, 1, day),
      library: 'test',
      model: 'test',
      detectedLanguage: 'en',
      transcript: text,
    );
    expect(latestMemoTranscript(null), isNull);
    expect(latestMemoTranscript([item(4, ' ')]), isNull);
    expect(
      latestMemoTranscript([item(2, ' latest '), item(3, ' '), item(1, 'old')]),
      'latest',
    );
  });

  setUpAll(() => registerFallbackValue(FakeLaunchOptions()));
  for (final assistant in MemoAssistant.values.where(
    (item) => item != MemoAssistant.share,
  )) {
    testWidgets(
      'copies the selected memo and opens ${assistant.label} without embedding it in the URL',
      (tester) async {
        final original = UrlLauncherPlatform.instance;
        final launcher = MockUrlLauncher();
        UrlLauncherPlatform.instance = launcher;
        addTearDown(() => UrlLauncherPlatform.instance = original);
        when(() => launcher.launchUrl(any(), any()))
            .thenAnswer((_) async => true);
        final clipboard = <String>[];
        final messenger = tester.binding.defaultBinaryMessenger
          ..setMockMethodCallHandler(SystemChannels.platform, (
            call,
          ) async {
            if (call.method == 'Clipboard.setData') {
              final data = call.arguments as Map<Object?, Object?>;
              clipboard.add(data['text']! as String);
            }
            return null;
          });
        addTearDown(
          () =>
              messenger.setMockMethodCallHandler(SystemChannels.platform, null),
        );
        const memo = 'Test memo about a project';
        await tester.pumpWidget(
          makeTestableWidgetWithScaffold(
            const MemoAssistantHandoff(transcript: memo),
            theme: DesignSystemTheme.dark(),
          ),
        );
        await tester.tap(find.text('Share memo with an assistant'));
        await tester.pumpAndSettle();
        expect(find.text(memo), findsOneWidget);
        expect(clipboard, isEmpty);
        await tester.tap(find.text(assistant.label));
        await tester.pumpAndSettle();
        expect(clipboard, [memo]);
        verify(() => launcher.launchUrl(assistant.address, any())).called(1);
      },
    );
  }
}
