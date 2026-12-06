import 'package:flutter/services.dart';
import 'package:lotti/classes/journal_entities.dart';
import 'package:lotti/features/design_system/components/action_modal/ds_action_row.dart';
import 'package:lotti/features/design_system/theme/design_tokens.dart';
import 'package:lotti/l10n/app_localizations_context.dart';
import 'package:material_ui/material_ui.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

/// A memo can have multiple transcriptions after a retry or model change.
String? latestMemoTranscript(List<AudioTranscript>? transcripts) {
  AudioTranscript? latest;
  for (final candidate in transcripts ?? const <AudioTranscript>[]) {
    if (candidate.transcript.trim().isNotEmpty &&
        (latest == null || !candidate.created.isBefore(latest.created))) {
      latest = candidate;
    }
  }
  return latest?.transcript.trim();
}

enum MemoAssistant {
  chatGpt('ChatGPT', 'https://chatgpt.com/'),
  claude('Claude', 'https://claude.ai/new'),
  muse('Muse', 'https://muse.ai/'),
  instinct('Instinct', 'https://app.instinct.com/'),
  share('', '');

  const MemoAssistant(this.label, this.address);
  final String label;
  final String address;
}

class MemoAssistantHandoff extends StatelessWidget {
  const MemoAssistantHandoff({required this.transcript, super.key});

  final String transcript;

  Future<void> _choose(BuildContext context) async {
    final strings = context.messages;
    final selected = await showDialog<MemoAssistant>(
      context: context,
      builder: (dialogContext) => SimpleDialog(
        title: Text(strings.memoAssistantAction),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 0, 24, 12),
            child: Text(strings.memoAssistantInstructions),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 0, 24, 12),
            child: Text(
              transcript,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          for (final choice in MemoAssistant.values)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(dialogContext, choice),
              child: Text(
                choice == MemoAssistant.share
                    ? strings.journalShareHint
                    : choice.label,
              ),
            ),
        ],
      ),
    );
    if (selected == null || !context.mounted) return;
    try {
      if (selected == MemoAssistant.share) {
        final box = context.findRenderObject() as RenderBox?;
        await SharePlus.instance.share(
          ShareParams(
            text: transcript,
            sharePositionOrigin: box != null && box.hasSize
                ? box.localToGlobal(Offset.zero) & box.size
                : null,
          ),
        );
        return;
      }
      await Clipboard.setData(ClipboardData(text: transcript));
      final opened = await launchUrl(
        Uri.parse(selected.address),
        mode: LaunchMode.externalApplication,
      );
      if (!opened && context.mounted) {
        _report(context, strings.memoAssistantLaunchFailed);
      }
    } on Exception {
      if (context.mounted) _report(context, strings.commonError);
    }
  }

  void _report(BuildContext context, String message) {
    ScaffoldMessenger.maybeOf(context)
        ?.showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) => DsActionRow(
    icon: LottiIcons.chat,
    title: context.messages.memoAssistantAction,
    onTap: () => _choose(context),
  );
}
