/// The signature step of confirming a Training record (issue #318, ADR-0052,
/// CONTEXT.md's Signature): before a Trainee's `confirmed` answer is sent they
/// choose what it is signed with - the Signature they keep, one drawn now, or
/// nothing at all.
///
/// It is a dialog, not a Screen, and it knows nothing about where the answer
/// goes: it resolves to a [TrainingAnswerSignature] (or null when dismissed,
/// so nothing is sent) and the Screen that opened it dispatches the answer.
/// Declining never opens it - a decline carries no Signature. The drawing
/// surface is the shared `SignaturePad`, and "no Signature" is a first-class
/// choice: signing never gates an answer, so a Trainee with no mark still
/// confirms and their cell stays empty for a hand signature.
///
/// **Drawn in `AppDialog` (issue #394, ADR-0058)** at [AppDialogSize.picker]
/// (460) — it is a choice among three, which is what that width is for. The
/// shell makes the content area the only scroller (so the outer
/// `SingleChildScrollView` this file used to wrap its choices in is gone), pins
/// the Cancel action under it, and turns the whole thing into a bottom sheet
/// when the box is narrow or the reader's text is large. Every control, key and
/// string is unchanged; only the Cancel action's key is now the shell's
/// (`AppDialog.actionKey` of this dialog's own id), the rename #398 established.
library;

import '../l10n/app_localizations.dart';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../theme.dart';
import '../widgets/app_dialog.dart';
import '../widgets/signature_pad.dart';
import 'training_record.dart';

/// Opens the dialog; null when the person dismissed it.
///
/// The Account door offers its Signature unseen. The shared floor device
/// (issue #319) has no Account to ask, so it passes what it read for the
/// identified Employee: [storedImage] is shown before it is applied, and
/// [offersStored] false (none kept) leaves no stored control at all.
Future<TrainingAnswerSignature?> showTrainingAnswerDialog(
  BuildContext context, {
  Uint8List? storedImage,
  bool offersStored = true,
}) =>
    showDialog<TrainingAnswerSignature>(
      context: context,
      builder: (_) => TrainingAnswerDialog(storedImage: storedImage, offersStored: offersStored),
    );

class TrainingAnswerDialog extends StatefulWidget {
  const TrainingAnswerDialog({super.key, this.storedImage, this.offersStored = true});

  /// The Signature the person keeps, when the caller can show it.
  final Uint8List? storedImage;

  /// Whether "Use my Signature" is offered at all.
  final bool offersStored;

  static const ValueKey<String> dialogKey = ValueKey<String>('training-answer-dialog');
  static const ValueKey<String> useStoredKey = ValueKey<String>('training-answer-use-stored');
  static const ValueKey<String> storedImageKey = ValueKey<String>('training-answer-stored-image');
  static const ValueKey<String> drawKey = ValueKey<String>('training-answer-draw');
  static const ValueKey<String> noneKey = ValueKey<String>('training-answer-none');
  static const ValueKey<String> padKey = ValueKey<String>('training-answer-pad');
  static const ValueKey<String> submitDrawnKey = ValueKey<String>('training-answer-submit-drawn');
  static const ValueKey<String> clearDrawnKey = ValueKey<String>('training-answer-clear-drawn');

  /// The dialog's one action, named through the shell that now draws it.
  static final ValueKey<String> cancelKey = AppDialog.actionKey(_cancelId);

  static const String _cancelId = 'training-answer-cancel';

  @override
  State<TrainingAnswerDialog> createState() => _TrainingAnswerDialogState();
}

class _TrainingAnswerDialogState extends State<TrainingAnswerDialog> {
  final SignaturePadController _pad = SignaturePadController();
  bool _drawing = false;

  @override
  void dispose() {
    _pad.dispose();
    super.dispose();
  }

  Future<void> _submitDrawn() async {
    final navigator = Navigator.of(context);
    final png = await _pad.toPng(AppColors.of(context).signatureInk);
    if (png == null) return;
    navigator.pop(DrawnAnswerSignature(png));
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final palette = AppColors.of(context);
    final muted = AppTypography.dense(context)?.copyWith(color: palette.textMuted);
    final storedImage = widget.storedImage;
    return AppDialog(
      key: TrainingAnswerDialog.dialogKey,
      title: l10n.trainingAnswerSignYourConfirmation,
      size: AppDialogSize.picker,
      actions: [
        AppDialogAction(
          id: TrainingAnswerDialog._cancelId,
          label: l10n.commonCancel,
          kind: AppDialogActionKind.dismiss,
          onPressed: () => Navigator.of(context).pop(),
        ),
      ],
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            widget.offersStored
                ? l10n.trainingAnswerChooseWhatYourAnswerIsSignedWith
                : l10n.trainingAnswerYouKeepNoSignatureDrawOneNow,
            style: muted,
          ),
          const SizedBox(height: Spacing.md),
          if (widget.offersStored && storedImage != null) ...[
            Text(l10n.trainingAnswerYourSignatureWhichUseMySignatureApplies, style: AppTypography.dense(context)),
            const SizedBox(height: Spacing.sm),
            Container(
              height: 90,
              alignment: Alignment.centerLeft,
              // On the Signature's own backdrop, so dark ink is not lost on a
              // dark surface (issue #366); clear in the light palette.
              child: ColoredBox(
                color: palette.signatureBackdrop,
                child: Image.memory(
                  storedImage,
                  key: TrainingAnswerDialog.storedImageKey,
                  semanticLabel: l10n.commonYourSignature,
                  fit: BoxFit.contain,
                  errorBuilder: (context, error, stackTrace) => Text(
                    l10n.commonThisSignatureCouldNotBeShown,
                    style: AppTypography.dense(context)?.copyWith(color: palette.onSignatureBackdrop),
                  ),
                ),
              ),
            ),
            const SizedBox(height: Spacing.md),
          ],
          Wrap(
            spacing: Spacing.sm,
            runSpacing: Spacing.sm,
            children: [
              if (widget.offersStored)
                FilledButton(
                  key: TrainingAnswerDialog.useStoredKey,
                  onPressed: () => Navigator.of(context).pop(const StoredAnswerSignature()),
                  child: Text(l10n.trainingAnswerUseMySignature),
                ),
              OutlinedButton(
                key: TrainingAnswerDialog.drawKey,
                onPressed: _drawing ? null : () => setState(() => _drawing = true),
                child: Text(l10n.trainingAnswerDrawOneNow),
              ),
              OutlinedButton(
                key: TrainingAnswerDialog.noneKey,
                onPressed: () => Navigator.of(context).pop(const NoAnswerSignature()),
                child: Text(l10n.trainingAnswerNoSignature),
              ),
            ],
          ),
          if (_drawing) ...[
            const SizedBox(height: Spacing.lg),
            SignaturePad(key: TrainingAnswerDialog.padKey, controller: _pad),
            const SizedBox(height: Spacing.md),
            ListenableBuilder(
              listenable: _pad,
              builder: (context, _) => Wrap(
                spacing: Spacing.sm,
                runSpacing: Spacing.sm,
                children: [
                  FilledButton(
                    key: TrainingAnswerDialog.submitDrawnKey,
                    onPressed: _pad.isEmpty ? null : _submitDrawn,
                    child: Text(l10n.trainingAnswerConfirmWithThisSignature),
                  ),
                  OutlinedButton(
                    key: TrainingAnswerDialog.clearDrawnKey,
                    onPressed: _pad.isEmpty ? null : _pad.clear,
                    child: Text(l10n.commonClear),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}
