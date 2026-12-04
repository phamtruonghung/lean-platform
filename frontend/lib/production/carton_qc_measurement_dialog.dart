/// The bag measurement dialog (Đo bao, issue #674, spec
/// `docs/specs/carton-qc-check.md` Q4, Q5): one bag of the carton, 2 overlap and
/// 8 length readings in mm, a result and a note.
///
/// **The bag is committed, not typed.** The serial comes from an `AppScanField`:
/// a reader's closing `Enter` (or a typed code finished with `Enter`) commits it.
/// The committed serial is held here, shown read-only, and is the only serial the
/// POST ever carries; editing the field afterwards drops the commitment, so what
/// is posted can never differ from what was last accepted. The ten readings stay
/// disabled until a bag of this carton is committed. A serial that is not one of
/// the carton's live bags is refused here, and nothing is posted.
///
/// **Readings** accept `,` or `.` as the decimal mark, at most one decimal, above
/// 0 (the server's own rule, `readReadings`). Min, max and average of each group
/// are recomputed as the inspector types, over the cells that hold a valid
/// number, rounded to one decimal as the server rounds them (`round1`).
///
/// **A refusal keeps the dialog open.** The dialog posts through the detail Bloc
/// it is given and listens to it: a write that came back without a refusal closes
/// the dialog (the detail has already been read again); one that came back with a
/// refusal says it inside the dialog and tells the Bloc the Screen need not say
/// it again.
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../l10n/app_localizations.dart';
import '../l10n/vocabulary.dart';
import '../status_tone.dart';
import '../theme.dart';
import '../widgets/app_banner.dart';
import '../widgets/app_dialog.dart';
import '../widgets/app_scan_field.dart';
import 'carton_qc.dart';
import 'carton_qc_detail_bloc.dart';

class CartonQcMeasurementDialog extends StatefulWidget {
  const CartonQcMeasurementDialog({super.key, required this.detail});

  /// The carton as the Screen read it: its live bags, and the bag the inspector
  /// arrived by scanning, if any.
  final CartonQcDetail detail;

  static const int overlapCount = 2;
  static const int lengthCount = 8;

  /// What the server accepts (`OVERLAP_MAX`, `LENGTH_MAX`: numeric(6,1), (7,1)).
  static const double overlapMax = 99999.9;
  static const double lengthMax = 999999.9;

  static const ValueKey<String> scanKey = ValueKey<String>('carton-qc-measure-scan');
  static const ValueKey<String> bagKey = ValueKey<String>('carton-qc-measure-bag');
  static const ValueKey<String> noteKey = ValueKey<String>('carton-qc-measure-note');
  static const ValueKey<String> resultKey = ValueKey<String>('carton-qc-measure-result');
  static const ValueKey<String> messageKey = ValueKey<String>('carton-qc-measure-message');
  static const ValueKey<String> overlapStatsKey = ValueKey<String>('carton-qc-measure-overlap-stats');
  static const ValueKey<String> lengthStatsKey = ValueKey<String>('carton-qc-measure-length-stats');
  static final ValueKey<String> saveKey = AppDialog.actionKey('carton-qc-measure-save');
  static final ValueKey<String> dismissKey = AppDialog.actionKey('carton-qc-measure-dismiss');

  /// Cells are numbered from 1, as the inspector reads them.
  static ValueKey<String> overlapCellKey(int index) => ValueKey<String>('carton-qc-measure-overlap-$index');
  static ValueKey<String> lengthCellKey(int index) => ValueKey<String>('carton-qc-measure-length-$index');

  @override
  State<CartonQcMeasurementDialog> createState() => _CartonQcMeasurementDialogState();
}

class _CartonQcMeasurementDialogState extends State<CartonQcMeasurementDialog> {
  final TextEditingController _scan = TextEditingController();
  final TextEditingController _note = TextEditingController();
  final List<TextEditingController> _overlap = [
    for (var i = 0; i < CartonQcMeasurementDialog.overlapCount; i++) TextEditingController(),
  ];
  final List<TextEditingController> _length = [
    for (var i = 0; i < CartonQcMeasurementDialog.lengthCount; i++) TextEditingController(),
  ];

  /// The bag the inspector committed; null until one of this carton's is.
  String? _serial;
  String _result = cartonQcPass;
  String? _message;
  bool _awaiting = false;

  static final RegExp _shape = RegExp(r'^(?:\d+(?:[.,]\d)?|[.,]\d)$');

  @override
  void initState() {
    super.initState();
    final scanned = widget.detail.scannedBag;
    if (scanned != null) {
      for (final bag in _liveBags) {
        if (bag.id == scanned) {
          _serial = bag.serial;
          _scan.text = bag.serial;
        }
      }
    }
  }

  @override
  void dispose() {
    _scan.dispose();
    _note.dispose();
    for (final controller in [..._overlap, ..._length]) {
      controller.dispose();
    }
    super.dispose();
  }

  Iterable<CartonQcBag> get _liveBags => widget.detail.bags.where((bag) => !bag.isCancelled);

  /// The reading in [raw], or null when it is blank, not a number, not above 0
  /// or beyond [max].
  static num? _parse(String raw, num max) {
    final text = raw.trim();
    if (!_shape.hasMatch(text)) return null;
    final value = double.parse(text.replaceAll(',', '.'));
    if (value <= 0 || value > max) return null;
    return value == value.truncateToDouble() ? value.toInt() : value;
  }

  static String _oneDecimal(num value) => ((value * 10).round() / 10).toStringAsFixed(1);

  void _commit(String code) {
    final matches = _liveBags.where((bag) => bag.serial == code);
    setState(() {
      if (matches.isEmpty) {
        _serial = null;
        _message = AppLocalizations.of(context).cartonQcMeasureBagNotInCarton(code);
      } else {
        _serial = matches.first.serial;
        _message = null;
      }
    });
  }

  /// Typing in the scan field withdraws the commitment: only `Enter` commits.
  void _scanChanged(String text) {
    if (_serial != null && text != _serial) setState(() => _serial = null);
  }

  void _submit() {
    final l10n = AppLocalizations.of(context);
    final serial = _serial;
    if (serial == null) {
      setState(() => _message = l10n.cartonQcMeasureNoBag);
      return;
    }
    final problems = <String>[];
    List<num> read(List<TextEditingController> cells, String Function(int) name, num max) {
      final values = <num>[];
      for (var i = 0; i < cells.length; i++) {
        final raw = cells[i].text.trim();
        final value = raw.isEmpty ? null : _parse(raw, max);
        if (raw.isEmpty) {
          problems.add(l10n.cartonQcMeasureCellEmpty(name(i + 1)));
        } else if (value == null) {
          problems.add(l10n.cartonQcMeasureCellInvalid(name(i + 1)));
        } else {
          values.add(value);
        }
      }
      return values;
    }

    final overlap = read(_overlap, l10n.cartonQcMeasureOverlapCell, CartonQcMeasurementDialog.overlapMax);
    final length = read(_length, l10n.cartonQcMeasureLengthCell, CartonQcMeasurementDialog.lengthMax);
    if (problems.isNotEmpty) {
      setState(() => _message = problems.join('\n'));
      return;
    }
    final note = _note.text.trim();
    if (_result == cartonQcFail && note.isEmpty) {
      setState(() => _message = l10n.cartonQcFailNoteRequired);
      return;
    }
    setState(() {
      _message = null;
      _awaiting = true;
    });
    context.read<CartonQcDetailBloc>().add(CartonQcMeasurementRecorded(
          serial: serial,
          overlapMm: overlap,
          lengthMm: length,
          result: _result,
          note: note.isEmpty ? null : note,
        ));
  }

  void _onState(BuildContext context, CartonQcDetailState state) {
    if (!_awaiting) return;
    if (state is CartonQcDetailUnavailable) {
      _awaiting = false;
      Navigator.of(context).pop();
      return;
    }
    if (state is! CartonQcDetailLoaded || state.busy) return;
    if (state.refusal == null) {
      _awaiting = false;
      Navigator.of(context).pop();
      return;
    }
    final l10n = AppLocalizations.of(context);
    setState(() {
      _awaiting = false;
      _message = _refusalMessage(l10n, state.refusalCode, state.refusal!);
    });
    // Said here; the Screen's own banner need not say it again.
    context.read<CartonQcDetailBloc>().add(const CartonQcRefusalDismissed());
  }

  static String _refusalMessage(AppLocalizations l10n, String? code, String message) => switch (code) {
        'OVERLAP_INVALID' => l10n.cartonQcMeasureErrorOverlap,
        'LENGTH_INVALID' => l10n.cartonQcMeasureErrorLength,
        'NOTE_REQUIRED' => l10n.cartonQcFailNoteRequired,
        'CARTON_CANCELLED' => l10n.cartonQcCartonCancelled,
        _ => message,
      };

  String _statsLine(AppLocalizations l10n, List<TextEditingController> cells, num max) {
    final values = [
      for (final cell in cells) ?_parse(cell.text, max),
    ];
    if (values.isEmpty) return l10n.cartonQcMeasurementStats('—', '—', '—');
    var min = values.first;
    var top = values.first;
    var sum = 0.0;
    for (final value in values) {
      if (value < min) min = value;
      if (value > top) top = value;
      sum += value;
    }
    return l10n.cartonQcMeasurementStats(_oneDecimal(min), _oneDecimal(top), _oneDecimal(sum / values.length));
  }

  Widget _cell(Key key, String label, TextEditingController controller) {
    final theme = Theme.of(context);
    return TextField(
      key: key,
      controller: controller,
      enabled: _serial != null,
      keyboardType: const TextInputType.numberWithOptions(decimal: true),
      inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]'))],
      style: theme.textTheme.titleMedium,
      onChanged: (_) => setState(() {}),
      decoration: InputDecoration(
        labelText: label,
        border: const OutlineInputBorder(),
        contentPadding: const EdgeInsets.symmetric(horizontal: Spacing.md, vertical: Spacing.lg),
      ),
    );
  }

  Widget _grid(List<Widget> cells, int columns) {
    final rows = <Widget>[];
    for (var start = 0; start < cells.length; start += columns) {
      final end = start + columns < cells.length ? start + columns : cells.length;
      rows.add(Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (var i = start; i < end; i++) ...[
            if (i > start) const SizedBox(width: Spacing.sm),
            Expanded(child: cells[i]),
          ],
        ],
      ));
    }
    return Column(
      children: [
        for (var i = 0; i < rows.length; i++) ...[
          if (i > 0) const SizedBox(height: Spacing.sm),
          rows[i],
        ],
      ],
    );
  }

  Widget _group(ThemeData theme, String title, ValueKey<String> statsKey, String stats) {
    return Padding(
      padding: const EdgeInsets.only(bottom: Spacing.sm),
      child: Wrap(
        spacing: Spacing.md,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text(title, style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w600)),
          Text(
            stats,
            key: statsKey,
            style: theme.textTheme.bodySmall?.copyWith(color: AppColors.of(context).textMuted),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final serial = _serial;
    final failing = _result == cartonQcFail;
    final noteEmpty = _note.text.trim().isEmpty;
    return BlocListener<CartonQcDetailBloc, CartonQcDetailState>(
      listener: _onState,
      child: AppDialog(
        title: l10n.cartonQcMeasureDialogTitle,
        size: AppDialogSize.wide,
        actions: [
          AppDialogAction(
            id: 'carton-qc-measure-dismiss',
            label: l10n.commonCancel,
            kind: AppDialogActionKind.dismiss,
            onPressed: _awaiting ? null : () => Navigator.of(context).pop(),
          ),
          AppDialogAction(
            id: 'carton-qc-measure-save',
            label: l10n.cartonQcMeasureSave,
            onPressed: _awaiting ? null : _submit,
          ),
        ],
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (_message != null) ...[
              AppBanner(key: CartonQcMeasurementDialog.messageKey, tone: StatusTone.danger, message: _message!),
              const SizedBox(height: Spacing.md),
            ],
            AppScanField(
              key: CartonQcMeasurementDialog.scanKey,
              controller: _scan,
              label: l10n.cartonQcMeasureScanLabel,
              helperText: l10n.cartonQcMeasureScanHelper,
              autofocus: _serial == null,
              onChanged: _scanChanged,
              onScanned: _commit,
            ),
            if (serial != null)
              Padding(
                padding: const EdgeInsets.only(bottom: Spacing.sm),
                child: Text(
                  l10n.cartonQcMeasurementBag(serial),
                  key: CartonQcMeasurementDialog.bagKey,
                  style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w600),
                ),
              ),
            const SizedBox(height: Spacing.md),
            _group(
              theme,
              l10n.cartonQcMeasurementOverlap,
              CartonQcMeasurementDialog.overlapStatsKey,
              _statsLine(l10n, _overlap, CartonQcMeasurementDialog.overlapMax),
            ),
            _grid([
              for (var i = 0; i < _overlap.length; i++)
                _cell(CartonQcMeasurementDialog.overlapCellKey(i + 1), l10n.cartonQcMeasureOverlapCell(i + 1), _overlap[i]),
            ], 2),
            const SizedBox(height: Spacing.lg),
            _group(
              theme,
              l10n.cartonQcMeasurementLength,
              CartonQcMeasurementDialog.lengthStatsKey,
              _statsLine(l10n, _length, CartonQcMeasurementDialog.lengthMax),
            ),
            LayoutBuilder(
              builder: (context, constraints) => _grid(
                [
                  for (var i = 0; i < _length.length; i++)
                    _cell(CartonQcMeasurementDialog.lengthCellKey(i + 1), l10n.cartonQcMeasureLengthCell(i + 1), _length[i]),
                ],
                // Two rows of four; two columns only where four would not fit.
                constraints.maxWidth >= AppLayout.atTextScale(context, 440) ? 4 : 2,
              ),
            ),
            const SizedBox(height: Spacing.lg),
            Text(l10n.cartonQcMeasureResultLabel, style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w600)),
            const SizedBox(height: Spacing.xs),
            SegmentedButton<String>(
              key: CartonQcMeasurementDialog.resultKey,
              showSelectedIcon: false,
              style: const ButtonStyle(minimumSize: WidgetStatePropertyAll(Size(0, AppTouchTarget.min))),
              segments: [
                ButtonSegment(value: cartonQcPass, label: Text(cartonQcResultLabel(l10n, cartonQcPass))),
                ButtonSegment(value: cartonQcFail, label: Text(cartonQcResultLabel(l10n, cartonQcFail))),
              ],
              selected: {_result},
              onSelectionChanged: (selection) => setState(() => _result = selection.first),
            ),
            const SizedBox(height: Spacing.md),
            TextField(
              key: CartonQcMeasurementDialog.noteKey,
              controller: _note,
              enabled: serial != null,
              minLines: 1,
              maxLines: 3,
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(
                labelText: failing ? l10n.cartonQcFailNoteLabel : l10n.cartonQcPassNoteLabel,
                helperText: failing && noteEmpty ? l10n.cartonQcFailNoteRequired : null,
                border: const OutlineInputBorder(),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
