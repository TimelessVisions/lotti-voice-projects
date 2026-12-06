import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:lotti/classes/journal_entities.dart';
import 'package:lotti/classes/task.dart';

/// A deterministic, project-scoped export. The revision includes task changes.
Map<String, Object?> projectSnapshot(ProjectEntry project, List<Task> tasks) {
  final sorted = [...tasks]..sort((a, b) => a.id.compareTo(b.id));
  final content = <String, Object?>{
    'id': project.id,
    'title': project.data.title,
    'description': project.entryText?.plainText ?? '',
    'tasks': [
      for (final task in sorted)
        {
          'id': task.id,
          'title': task.data.title,
          'status': task.data.status.toDbString,
        },
    ],
  };
  return {
    ...content,
    'revision': sha256.convert(utf8.encode(jsonEncode(content))).toString(),
  };
}

class ProjectProposal {
  const ProjectProposal._(
    this.projectId,
    this.baseRevision,
    this.title,
    this.description,
    this.reason,
    this.id,
  );

  factory ProjectProposal.parse(
    Object? value,
    String projectId, {
    bool remote = false,
  }) {
    if (value is! Map<String, dynamic> || value['projectId'] != projectId) {
      throw const FormatException('Incorrect project');
    }
    final revision = value['baseRevision'];
    final changes = value['changes'];
    final reason = value['reason'];
    final id = value['id'];
    if (revision is! String ||
        !RegExp(r'^[a-f0-9]{64}$').hasMatch(revision) ||
        changes is! Map<String, dynamic> ||
        changes.isEmpty ||
        changes.keys.any((key) => key != 'title' && key != 'description') ||
        (reason != null && (reason is! String || reason.length > 4000)) ||
        (remote &&
            (id is! String ||
                !RegExp(r'^[a-zA-Z0-9_-]{1,128}$').hasMatch(id)))) {
      throw const FormatException('Invalid proposal');
    }
    final title = changes['title'];
    final description = changes['description'];
    if ((changes.containsKey('title') &&
            (title is! String ||
                title.trim().isEmpty ||
                title.length > 1000)) ||
        (changes.containsKey('description') &&
            (description is! String || description.length > 50000))) {
      throw const FormatException('Invalid fields');
    }
    return ProjectProposal._(
      projectId,
      revision,
      title as String?,
      description as String?,
      reason as String?,
      remote ? id as String : null,
    );
  }

  final String projectId;
  final String baseRevision;
  final String? title;
  final String? description;
  final String? reason;
  final String? id;
}

String assistantProjectContext(Map<String, Object?> snapshot) =>
    const JsonEncoder.withIndent('  ').convert({
      'project': snapshot,
      'instructions': 'Review this project. Return a JSON object with projectId, baseRevision, changes, and an optional reason. Include only title and/or description in changes.',
      'replyExample': {
        'projectId': snapshot['id'],
        'baseRevision': snapshot['revision'],
        'changes': {'title': snapshot['title']},
      },
    });
