import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:lotti/classes/entry_text.dart';
import 'package:lotti/features/design_system/theme/design_tokens.dart';
import 'package:lotti/features/projects/service/project_exchange.dart';
import 'package:lotti/features/projects/service/project_relay_client.dart';
import 'package:lotti/l10n/app_localizations_context.dart';
import 'package:lotti/logic/repositories/project_repository.dart';
import 'package:lotti/providers/service_providers.dart';
import 'package:material_ui/material_ui.dart';
import 'package:share_plus/share_plus.dart';

class ProjectExchangePage extends ConsumerStatefulWidget {
  const ProjectExchangePage({required this.projectId, super.key});
  final String projectId;

  @override
  ConsumerState<ProjectExchangePage> createState() =>
      _ProjectExchangePageState();
}

class _ProjectExchangePageState extends ConsumerState<ProjectExchangePage> {
  final _url = TextEditingController();
  final _token = TextEditingController();
  final _client = http.Client();
  Map<String, Object?>? _snapshot;
  List<ProjectProposal> _pending = [];
  String? _notice;
  String? _storedToken;
  String? _storedOrigin;
  bool _busy = true;
  String get _settingsKey => 'project-relay-${widget.projectId}';
  String get _receiptKey => '$_settingsKey-receipt';

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      await _refresh();
      final settings = await ref
          .read(secureStorageProvider)
          .readValue(_settingsKey);
      if (settings != null && mounted) {
        final data = jsonDecode(settings) as Map<String, dynamic>;
        _url.text = data['url'] as String;
        _token.text = data['token'] as String;
        _storedToken = _token.text;
        _storedOrigin = ProjectRelayClient.validateUrl(_url.text).origin;
      }
    } on Object {
      if (mounted) _notice = context.messages.commonError;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _refresh() async {
    final repo = ref.read(projectRepositoryProvider);
    final project = await repo.getProjectById(widget.projectId);
    if (project == null || project.meta.deletedAt != null) {
      throw StateError('Missing project');
    }
    _snapshot = projectSnapshot(
      project,
      await repo.getTasksForProject(widget.projectId),
    );
  }

  Future<void> _run(
    Future<void> Function() operation, {
    bool relay = false,
  }) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _notice = null;
    });
    try {
      await operation();
    } on FormatException {
      if (mounted) {
        _notice = relay
            ? context.messages.projectExchangeFailed
            : context.messages.projectExchangeInvalid;
      }
    } on Object {
      if (mounted) {
        _notice = relay
            ? context.messages.projectExchangeFailed
            : context.messages.commonError;
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<ProjectRelayClient> _relay() async {
    final relay = ProjectRelayClient(_url.text, _token.text.trim(), _client);
    final store = ref.read(secureStorageProvider);
    await store.writeValue(
      _settingsKey,
      jsonEncode({'url': relay.base.toString(), 'token': relay.token}),
    );
    _storedToken = relay.token;
    _storedOrigin = relay.base.origin;
    final receipt = await store.readValue(_receiptKey);
    if (receipt != null) {
      final data = jsonDecode(receipt) as Map<String, dynamic>;
      if (data['url'] == relay.base.toString()) {
        await _refresh();
        await relay.publish(_snapshot!);
        await relay.resolve(data['id'] as String, applied: true);
        await store.delete(key: _receiptKey);
        _pending = _pending.where((p) => p.id != data['id']).toList();
      }
    }
    return relay;
  }

  Future<void> _fetch() async {
    final relay = await _relay();
    final proposals = await relay.proposals(widget.projectId);
    await _refresh();
    _pending = [..._pending.where((p) => p.id == null), ...proposals];
    if (mounted && proposals.isEmpty) {
      _notice = context.messages.projectExchangeEmpty;
    }
  }

  Future<void> _publish() async {
    await _refresh();
    final relay = await _relay();
    await relay.publish(_snapshot!);
    if (mounted) _notice = context.messages.projectExchangePublished;
  }

  Future<void> _paste() async {
    final clipboard = await Clipboard.getData(Clipboard.kTextPlain);
    var text = clipboard?.text?.trim() ?? '';
    if (text.startsWith('```')) {
      text = text
          .replaceFirst(RegExp(r'^```(?:json)?\s*'), '')
          .replaceFirst(RegExp(r'\s*```$'), '');
    }
    final proposal = ProjectProposal.parse(jsonDecode(text), widget.projectId);
    await _refresh();
    _pending = [proposal, ..._pending.where((p) => p.id != null)];
  }

  Future<void> _resolve(ProjectProposal p, {required bool apply}) async {
    final repo = ref.read(projectRepositoryProvider);
    final store = ref.read(secureStorageProvider);
    final relay = p.id != null ? await _relay() : null;
    if (!_pending.contains(p)) return;
    if (apply) {
      final project = await repo.getProjectById(widget.projectId);
      if (project == null || project.meta.deletedAt != null) {
        throw StateError('Missing project');
      }
      final updated = project.copyWith(
        data: project.data.copyWith(title: p.title ?? project.data.title),
        entryText:
            p.description == null ||
                p.description == project.entryText?.plainText
            ? project.entryText
            : EntryText(plainText: p.description!),
      );
      final applied = await repo.updateProject(
        updated,
        matchesBaseline: (persisted) async {
          if (persisted != project) return false;
          final tasks = await repo.getTasksForProject(widget.projectId);
          return projectSnapshot(persisted, tasks)['revision'] ==
              p.baseRevision;
        },
      );
      if (!applied) {
        await _refresh();
        if (mounted) _notice = context.messages.projectExchangeStale;
        return;
      }
      if (relay != null) {
        await store.writeValue(
          _receiptKey,
          jsonEncode({'url': relay.base.toString(), 'id': p.id}),
        );
      }
      await _refresh();
    }
    if (relay != null) {
      if (apply) await relay.publish(_snapshot!);
      await relay.resolve(p.id!, applied: apply);
      if (apply) await store.delete(key: _receiptKey);
    }
    _pending = _pending.where((item) => item != p).toList();
    if (mounted && apply) _notice = context.messages.projectExchangeUpdated;
  }

  @override
  void dispose() {
    _url.dispose();
    _token.dispose();
    _client.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final m = context.messages;
    final tokens = context.designTokens;
    final snapshot = _snapshot;
    return Scaffold(
      appBar: AppBar(title: Text(m.projectExchange)),
      body: SafeArea(
        child: ListView(
          padding: EdgeInsets.all(tokens.spacing.step5),
          children: [
            if (_busy) const LinearProgressIndicator(),
            if (_notice case final String notice)
              Semantics(liveRegion: true, child: Text(notice)),
            if (snapshot != null) ...[
              Text(
                snapshot['title']! as String,
                style: tokens.typography.styles.heading.heading2,
              ),
              ExpansionTile(
                title: Text(m.projectExchange),
                subtitle: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      m.tasksSavedFiltersTaskCount(
                        (snapshot['tasks']! as List<Object?>).length,
                      ),
                    ),
                    if ((snapshot['description']! as String).isNotEmpty)
                      Text(
                        snapshot['description']! as String,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                  ],
                ),
                children: [SelectableText(assistantProjectContext(snapshot))],
              ),
              Wrap(
                children: [
                  TextButton.icon(
                    icon: const Icon(LottiIcons.copy),
                    label: Text(m.taskDocumentsCopyAction),
                    onPressed: _busy
                        ? null
                        : () => _run(() async {
                            await _refresh();
                            await Clipboard.setData(
                              ClipboardData(
                                text: assistantProjectContext(_snapshot!),
                              ),
                            );
                          }),
                  ),
                  Builder(
                    builder: (buttonContext) => TextButton.icon(
                      icon: const Icon(LottiIcons.send),
                      label: Text(m.aiImpactChartShareSegment),
                      onPressed: _busy
                          ? null
                          : () => _run(() async {
                              final box =
                                  buttonContext.findRenderObject()!
                                      as RenderBox;
                              final origin =
                                  box.localToGlobal(Offset.zero) & box.size;
                              await _refresh();
                              await SharePlus.instance.share(
                                ShareParams(
                                  text: assistantProjectContext(_snapshot!),
                                  sharePositionOrigin: origin,
                                ),
                              );
                            }),
                    ),
                  ),
                  TextButton.icon(
                    icon: const Icon(LottiIcons.clipboard),
                    label: Text(m.projectExchangePaste),
                    onPressed: _busy ? null : () => _run(_paste),
                  ),
                ],
              ),
              TextField(
                controller: _url,
                enabled: !_busy,
                keyboardType: TextInputType.url,
                autocorrect: false,
                onChanged: (value) {
                  if (_token.text == _storedToken) {
                    final parsed = Uri.tryParse(value);
                    if (parsed == null ||
                        parsed.host.isEmpty ||
                        !{'http', 'https'}.contains(parsed.scheme) ||
                        parsed.origin != _storedOrigin) {
                      _token.clear();
                    }
                  }
                  _discardRemoteProposals();
                },
                decoration: InputDecoration(
                  labelText: m.projectExchangeUrl,
                  hintText: 'https://…',
                ),
              ),
              TextField(
                controller: _token,
                enabled: !_busy,
                obscureText: true,
                autocorrect: false,
                enableSuggestions: false,
                onChanged: (_) => _discardRemoteProposals(),
                decoration: InputDecoration(labelText: m.projectExchangeToken),
              ),
              Wrap(
                children: [
                  TextButton(
                    onPressed: _busy ? null : () => _run(_publish, relay: true),
                    child: Text(m.projectExchangePublish),
                  ),
                  TextButton(
                    onPressed: _busy ? null : () => _run(_fetch, relay: true),
                    child: Text(m.projectExchangeFetch),
                  ),
                ],
              ),
              for (final p in _pending)
                Card(
                  child: Padding(
                    padding: EdgeInsets.all(tokens.spacing.step5),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (p.reason != null) Text(p.reason!),
                        if (p.title != null)
                          ListTile(
                            title: Text(m.projectTitleLabel),
                            subtitle: Text('${snapshot['title']} → ${p.title}'),
                          ),
                        if (p.description != null)
                          ListTile(
                            title: Text(m.projectShowcaseDescriptionTitle),
                            subtitle: Text(
                              '${snapshot['description']} → ${p.description}',
                            ),
                          ),
                        if (p.baseRevision != snapshot['revision'])
                          Text(m.projectExchangeStale),
                        Wrap(
                          children: [
                            TextButton(
                              onPressed:
                                  _busy ||
                                      p.baseRevision != snapshot['revision']
                                  ? null
                                  : () => _run(
                                      () => _resolve(p, apply: true),
                                      relay: p.id != null,
                                    ),
                              child: Text(m.tasksLabelsSheetApply),
                            ),
                            TextButton(
                              onPressed: _busy
                                  ? null
                                  : () => _run(
                                      () => _resolve(p, apply: false),
                                      relay: p.id != null,
                                    ),
                              child: Text(m.agentTemplateEvolveReject),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ],
        ),
      ),
    );
  }

  void _discardRemoteProposals() {
    if (_pending.any((p) => p.id != null)) {
      setState(() => _pending = _pending.where((p) => p.id == null).toList());
    }
  }
}
