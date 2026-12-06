import 'package:file_selector_platform_interface/file_selector_platform_interface.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lotti/features/journal/ui/widgets/create/import_voice_memos_item.dart';
import 'package:lotti/logic/repositories/speech_repository.dart';
import 'package:lotti/providers/service_providers.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../../mocks/mocks.dart';
import '../../../../../widget_test_utils.dart';

void main() {
  testWidgets('opens the multi-file M4A picker and can retry after cancel', (
    tester,
  ) async {
    final original = FileSelectorPlatform.instance;
    final picker = FakeFileSelectorPlatform();
    FileSelectorPlatform.instance = picker;
    addTearDown(() => FileSelectorPlatform.instance = original);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          domainLoggerProvider.overrideWithValue(MockDomainLogger()),
          speechRepositoryProvider.overrideWithValue(MockSpeechRepository()),
        ],
        child: makeTestableWidget2(
          const Scaffold(body: ImportVoiceMemosItem()),
        ),
      ),
    );
    for (var attempt = 0; attempt < 2; attempt++) {
      picker.lastAcceptedTypeGroups = null;
      await tester.tap(find.text('Import voice memos'));
      await tester.pumpAndSettle();
      final filter = picker.lastAcceptedTypeGroups!.single;
      expect(filter.extensions, ['m4a']);
      expect(filter.uniformTypeIdentifiers, ['public.mpeg-4-audio']);
      expect(find.byType(ImportVoiceMemosItem), findsOneWidget);
    }
  });
}
