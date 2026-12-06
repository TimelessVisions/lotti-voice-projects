import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:lotti/classes/journal_entities.dart';
import 'package:lotti/database/conversions.dart';
import 'package:lotti/features/design_system/components/context_menus/design_system_context_menu_button.dart';
import 'package:lotti/features/design_system/theme/design_system_theme.dart';
import 'package:lotti/features/projects/ui/pages/project_details_page.dart';
import 'package:lotti/features/projects/ui/pages/project_exchange_page.dart';
import 'package:lotti/providers/service_providers.dart';
import 'package:lotti/services/secure_storage.dart';
import 'package:lotti/utils/consts.dart';
import 'package:material_ui/material_ui.dart';

import '../test/features/projects/test_utils.dart';
import '../test/helpers/test_app.dart';
import 'tutorial/tutorial_harness.dart';

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'iPhone project context and reviewed reply survive a database read',
    (tester) async {
      final harness = await TutorialAppHarness.setUp(
        aiConfigs: const [],
        languageCode: 'en',
        seedDemoWorld: false,
        inMemoryJournal: false,
        configFlags: const {enableProjectsFlag: true},
      );
      addTearDown(harness.dispose);
      const id = 'a16b8c1a-4196-40b8-9b9a-3fc2512e6110';
      final category = harness.world.category;
      await harness.persistenceLogic.upsertEntityDefinition(category);
      final project = makeTestProject(
        id: id,
        title: 'Simulator fixture',
        categoryId: category.id,
      );
      await harness.journalDb.upsertJournalDbEntity(toDbEntity(project));
      try {
        await tester.pumpWidget(
          makeTestableWidget2(
            const ProjectDetailsPage(projectId: id),
            overrides: [
              ...harness.providerOverrides(),
              secureStorageProvider.overrideWithValue(SecureStorage()),
            ],
            theme: DesignSystemTheme.dark(),
            locale: const Locale('en'),
          ),
        );
        final details = find.byType(ProjectDetailsPage);
        await _waitFor(tester, details);
        final menu = find
            .descendant(
              of: details,
              matching: find.byWidgetPredicate(
                (widget) =>
                    widget is DesignSystemContextMenuButton &&
                    widget.items.any(
                      (item) => item.label == 'Project assistant exchange',
                    ),
              ),
            )
            .hitTestable();
        await _waitFor(tester, menu);
        await binding.takeScreenshot('iphone-project-detail');
        await tester.tap(menu);
        final exchange = find.text('Project assistant exchange');
        await _waitFor(tester, exchange);
        await tester.tap(exchange.first);

        final screen = find.byType(ProjectExchangePage);
        Finder label(String text) =>
            find.descendant(of: screen, matching: find.text(text));
        await _waitFor(tester, label('Copy'));
        await tester.tap(label('Copy'));
        Map<String, dynamic>? snapshot;
        for (var frame = 0; frame < 80 && snapshot == null; frame++) {
          await tester.pump(const Duration(milliseconds: 100));
          final copied = await Clipboard.getData(Clipboard.kTextPlain);
          if (copied?.text?.startsWith('{') ?? false) {
            final payload = jsonDecode(copied!.text!) as Map<String, dynamic>;
            snapshot = payload['project'] as Map<String, dynamic>?;
          }
        }
        expect(snapshot?['id'], id);
        expect(snapshot?['title'], 'Simulator fixture');
        const updated = 'Reviewed on iPhone';
        await Clipboard.setData(
          ClipboardData(
            text: jsonEncode({
              'projectId': id,
              'baseRevision': snapshot!['revision'],
              'changes': {'title': updated},
            }),
          ),
        );
        await tester.tap(label('Paste assistant reply'));
        final apply = label('Apply');
        await _waitFor(tester, apply);
        await tester.ensureVisible(apply);
        await tester.pump(const Duration(milliseconds: 250));
        expect(
          (await harness.journalDb.journalEntityById(
            id,
          ) as ProjectEntry?)?.data.title,
          project.data.title,
        );
        await binding.takeScreenshot('iphone-project-exchange-review');
        await tester.tap(apply);
        await _waitFor(tester, label('Project updated'));
        final saved =
            await harness.journalDb.journalEntityById(id) as ProjectEntry?;
        expect(saved?.data.title, updated);
        await binding.takeScreenshot('iphone-project-exchange-applied');
      } on Object {
        await binding.takeScreenshot('iphone-project-exchange-failure');
        rethrow;
      }
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    },
    timeout: const Timeout(Duration(minutes: 3)),
  );
}

Future<void> _waitFor(WidgetTester tester, Finder finder) async {
  for (var frame = 0; frame < 150 && finder.evaluate().isEmpty; frame++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
  if (finder.evaluate().isEmpty) {
    final screenText = tester
        .widgetList<Text>(find.byType(Text))
        .map((text) => text.data ?? text.textSpan?.toPlainText())
        .whereType<String>()
        .take(30)
        .join(' | ');
    fail('Expected $finder. Mounted text: $screenText');
  }
  expect(
    finder,
    findsWidgets,
    reason: 'Expected $finder on the iPhone simulator',
  );
}
