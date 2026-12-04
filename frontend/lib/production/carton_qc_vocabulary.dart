/// The fixed sets the carton QC check is read in (issue #673), declared once.
///
/// **Wires and tones only.** The words each wire reads as live in
/// `l10n/vocabulary.dart` (`cartonQcStatusLabel`, `cartonQcResultLabel`,
/// `cartonQcCheckStatusLabel`), so a Vietnamese reader gets Vietnamese words
/// (ADR-0062); the colour each tile kind wears is resolved from a [StatusTone]
/// by the theme, never named here.
///
/// **A tile is one of four kinds** (spec Q1), decided from what the server sent
/// and nothing else: a live check outranks the carton's fullness, because a
/// confirmed carton is the later fact. A cancelled carton has no kind: it is
/// never drawn.
library;

import '../status_tone.dart';
import 'carton_qc.dart';

enum CartonQcTileKind {
  /// Not yet full (`status = open`): red.
  open(StatusTone.danger),

  /// Full (`status = complete`) with no live check: green.
  complete(StatusTone.success),

  /// Confirmed Đạt: blue, with a tick.
  pass(StatusTone.info),

  /// Confirmed Không đạt: an amber fill and outline with a cross, so it cannot be read
  /// as "not yet full".
  fail(StatusTone.warning);

  const CartonQcTileKind(this.tone);

  /// The meaning the tile's colour carries; the theme turns it into a colour.
  final StatusTone tone;

  /// The wire a [CartonQcTileKind]'s label is looked up by: a carton `status`
  /// for the first two, a check `result` for the others.
  String get wire => switch (this) {
        open => cartonQcOpen,
        complete => cartonQcComplete,
        pass => cartonQcPass,
        fail => cartonQcFail,
      };

  /// Whether the tile also carries a 2px outline in its tone, over its fill.
  bool get outlined => this == fail;
}

abstract final class CartonQcVocabulary {
  /// A carton's statuses, in the order the server uses them.
  static const List<String> cartonStatuses = [cartonQcOpen, cartonQcComplete, cartonQcCancelled];

  /// A check's results.
  static const List<String> results = [cartonQcPass, cartonQcFail];

  /// A check's statuses.
  static const List<String> checkStatuses = [cartonQcCheckLive, cartonQcCheckCancelled];

  /// The kind [tile] is drawn as.
  static CartonQcTileKind kindOf(CartonQcTile tile) {
    if (tile.qc == cartonQcPass) return CartonQcTileKind.pass;
    if (tile.qc == cartonQcFail) return CartonQcTileKind.fail;
    return tile.isComplete ? CartonQcTileKind.complete : CartonQcTileKind.open;
  }
}
