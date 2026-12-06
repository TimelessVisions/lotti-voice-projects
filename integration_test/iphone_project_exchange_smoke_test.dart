import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:lotti/beamer/beamer_app.dart';
import 'package:lotti/classes/journal_entities.dart';
import 'package:lotti/database/conversions.dart';
import 'package:lotti/features/design_system/components/context_menus/design_system_context_menu_button.dart';
import 'package:lotti/features/projects/ui/pages/project_details_page.dart';
import 'package:lotti/features/projects/ui/pages/project_exchange_page.dart';
import 'package:lotti/utils/consts.dart';
import 'package:material_ui/material_ui.dart';

import '../test/features/projects/test_utils.dart';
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
      final project = makeTestProject(id: id, title: 'Simulator fixture');
      await harness.journalDb.upsertJournalDbEntity(toDbEntity(project));
      await tester.pumpWidget(
        ProviderScope(
          overrides: harness.providerOverrides(),
          child: MyBeamerApp(
            navService: harness.navService,
            userActivityService: harness.userActivityService,
          ),
        ),
      );
      harness.navService.beamToNamedWhenReady('/projects/$id');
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
    debugDumpApp();
  }
  expect(
    finder,
    findsWidgets,
    reason: 'Expected $finder on the iPhone simulator',
  );
}
