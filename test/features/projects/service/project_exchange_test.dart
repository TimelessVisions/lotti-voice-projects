import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:lotti/features/projects/service/project_exchange.dart';

import '../test_utils.dart';

void main() {
  test('context revision follows project content and stable task order', () {
    final p = makeTestProject(id: 'p1');
    final a = makeTestTask(id: 'a', title: 'First task');
    final b = makeTestTask(id: 'b', title: 'Second task');
    final snapshot = projectSnapshot(p, [b, a]);
    expect(snapshot, projectSnapshot(p, [a, b]));
    expect(projectSnapshot(p, [a])['revision'], isNot(snapshot['revision']));
    final context =
        jsonDecode(assistantProjectContext(snapshot)) as Map<String, dynamic>;
    final reply = ProjectProposal.parse(context['replyExample'], p.meta.id);
    expect(reply.baseRevision, snapshot['revision']);
    expect(reply.title, p.data.title);
  });
  final revision = 'a' * 64;
  final proposal = {
    'projectId': 'p1',
    'baseRevision': revision,
    'changes': {'description': ''},
  };

  test(
    'allows clearing a description and rejects cross-project or unknown edits',
    () {
      expect(ProjectProposal.parse(proposal, 'p1').description, '');
      expect(
        () => ProjectProposal.parse(proposal, 'p2'),
        throwsFormatException,
      );
      expect(
        () => ProjectProposal.parse({
          ...proposal,
          'changes': {'due': 'today'},
        }, 'p1'),
        throwsFormatException,
      );
      expect(
        () => ProjectProposal.parse({
          ...proposal,
          'changes': {'title': ' '},
        }, 'p1'),
        throwsFormatException,
      );
      expect(
        () => ProjectProposal.parse(proposal, 'p1', remote: true),
        throwsFormatException,
      );
    },
  );
}
