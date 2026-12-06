import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lotti/classes/journal_entities.dart';
import 'package:lotti/features/projects/service/project_exchange.dart';
import 'package:lotti/features/projects/ui/pages/project_exchange_page.dart';
import 'package:lotti/logic/repositories/project_repository.dart';
import 'package:lotti/providers/service_providers.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mocktail/mocktail.dart';

import '../../../../mocks/mocks.dart';
import '../../../../widget_test_utils.dart';
import '../../test_utils.dart';

Future<void> openAndPaste(
  WidgetTester tester,
  ProjectRepository repo,
  Map<String, Object?> proposal,
) async {
  setTestSurfaceSize(tester, const Size(390, 844));
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        ..setMockMethodCallHandler(SystemChannels.platform, (call) async {
          if (call.method == 'Clipboard.getData') {
            return {
              'text': jsonEncode(proposal),
            };
          }
          return null;
        });
  addTearDown(
    () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
  );
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        projectRepositoryProvider.overrideWithValue(repo),
        secureStorageProvider.overrideWithValue(MockSecureStorage()),
      ],
      child: makeTestableWidget2(const ProjectExchangePage(projectId: 'p1')),
    ),
  );
  await tester.pumpAndSettle();
  await tester.tap(find.text('Paste assistant reply'));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('stale pasted changes are shown for review with Apply disabled', (
    tester,
  ) async {
    final repo = MockProjectRepository();
    final project = makeTestProject(id: 'p1', title: 'New title');
    when(() => repo.getProjectById('p1')).thenAnswer((_) async => project);
    when(() => repo.getTasksForProject('p1')).thenAnswer((_) async => []);
    await openAndPaste(tester, repo, {
      'projectId': 'p1',
      'baseRevision': '0' * 64,
      'changes': {'title': 'Old suggestion'},
    });
    final apply = find.widgetWithText(TextButton, 'Apply');
    await tester.ensureVisible(apply);
    expect(tester.widget<TextButton>(apply).onPressed, isNull);
    expect(find.text('New title → Old suggestion'), findsOneWidget);
  });

  testWidgets('current reply updates only proposed fields after Apply', (
    tester,
  ) async {
    final original = makeTestProject(
      id: 'p1',
      title: 'Original title',
      categoryId: 'cat1',
    );
    final repo = _EditableProjectRepository(original);
    await openAndPaste(tester, repo, {
      'projectId': original.id,
      'baseRevision': projectSnapshot(original, [])['revision'],
      'changes': {
        'title': 'Approved title',
        'description': 'Approved description',
      },
    });
    expect(repo.persisted, original);
    expect(repo.writes, 0);
    final apply = find.widgetWithText(TextButton, 'Apply');
    await tester.ensureVisible(apply);
    await tester.tap(apply);
    await tester.pumpAndSettle();
    expect(repo.writes, 1);
    expect(repo.persisted.meta, original.meta);
    expect(
      repo.persisted.data,
      original.data.copyWith(title: 'Approved title'),
    );
    expect(repo.persisted.entryText?.plainText, 'Approved description');
    expect(find.text('Project updated'), findsOneWidget);
    expect(apply, findsNothing);
  });
}

class _EditableProjectRepository extends MockProjectRepository {
  new(this.persisted);
  ProjectEntry persisted;
  int writes = 0;

  @override
  Future<ProjectEntry?> getProjectById(String id) async => persisted;

  @override
  Future<List<Task>> getTasksForProject(String id) async => [];

  @override
  Future<bool> updateProject(
    ProjectEntry project, {
    Future<bool> Function(ProjectEntry persisted)? matchesBaseline,
  }) async {
    if (matchesBaseline == null || !await matchesBaseline(persisted)) {
      return false;
    }
    persisted = project;
    writes++;
    return true;
  }
}
