import 'package:file_selector/file_selector.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lotti/features/design_system/components/action_modal/ds_action_row.dart';
import 'package:lotti/features/design_system/components/toasts/design_system_toast.dart';
import 'package:lotti/features/design_system/components/toasts/toast_messenger.dart';
import 'package:lotti/features/design_system/theme/design_tokens.dart';
import 'package:lotti/l10n/app_localizations_context.dart';
import 'package:lotti/logic/audio_import.dart';
import 'package:lotti/logic/repositories/speech_repository.dart';
import 'package:lotti/providers/service_providers.dart';
import 'package:lotti/services/domain_logging.dart';
import 'package:material_ui/material_ui.dart';

/// Opens the iOS Files picker from the same Add menu as the recorder.
class ImportVoiceMemosItem extends ConsumerStatefulWidget {
  const new({this.linkedFromId, this.categoryId, super.key});

  final String? linkedFromId;
  final String? categoryId;

  @override
  ConsumerState<ImportVoiceMemosItem> createState() => _ImportVoiceMemosState();
}

class _ImportVoiceMemosState extends ConsumerState<ImportVoiceMemosItem> {
  bool _busy = false;

  Future<void> _pick() async {
    if (_busy) return;
    setState(() => _busy = true);
    final logger = ref.read(domainLoggerProvider);
    final repository = ref.read(speechRepositoryProvider);
    final messages = context.messages;
    final linkedId = widget.linkedFromId;
    final categoryId = widget.categoryId;
    try {
      final files = await openFiles(
        acceptedTypeGroups: const [
          XTypeGroup(
            label: 'M4A',
            extensions: ['m4a'],
            uniformTypeIdentifiers: ['public.mpeg-4-audio'],
          ),
        ],
      );
      if (files.isEmpty) return;
      final imported = await importAudioXFiles(
        files,
        linkedId: linkedId,
        categoryId: categoryId,
        speechRepository: repository,
        domainLogger: logger,
      );
      if (!mounted) return;
      context.showToast(
        tone: imported == files.length
            ? DesignSystemToastTone.success
            : DesignSystemToastTone.error,
        title: messages.voiceMemoImportResult(imported, files.length),
      );
      Navigator.of(context).pop();
    } catch (error, stackTrace) {
      logger.error(
        LogDomain.speech,
        error,
        stackTrace: stackTrace,
        subDomain: 'pickVoiceMemos',
      );
      if (mounted) {
        context.showToast(
          tone: DesignSystemToastTone.error,
          title: messages.voiceMemoImportFailed,
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => DsActionRow(
    icon: LottiIcons.audioFile,
    title: context.messages.addActionImportVoiceMemos,
    subtitle: context.messages.addActionImportVoiceMemosHint,
    tone: DsActionRowTone.accent,
    trailing: DsActionRowTrailing.chevron,
    onTap: _busy ? null : _pick,
  );
}
