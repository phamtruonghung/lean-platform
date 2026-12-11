/// The sound and the buzz a tem scan gives back.
///
/// A person holding a phone over a glossy bag looks at the label, not the screen,
/// so each moment of a read has its own cue (#667): one short beep when a
/// symbol is held, two rising notes when a whole tem is read, three when the
/// carton's last bag closes it, and a low flat tone when a read is refused or its
/// hold runs out. On the web a cue is a tone on a Web Audio context plus
/// `navigator.vibrate` where the browser has it; on the native builds it is the
/// platform's haptics.
///
/// **No method throws.** A cue is a courtesy: a device with no sound, a browser
/// that blocks audio, or a context that was closed already makes every call a
/// no-op, never an error in the scan that asked for it.
library;

import 'tem_feedback_stub.dart' if (dart.library.js_interop) 'tem_feedback_web.dart' as impl;

abstract interface class TemFeedback {
  /// One half of a tem was read and is held.
  Future<void> symbolHeld();

  /// A whole tem (both symbols) was read.
  Future<void> labelDone();

  /// The carton's last bag was accepted: the carton is full.
  Future<void> cartonDone();

  /// A read was refused, or a held half ran out of time.
  Future<void> refused();

  /// The reader scanned a code the tem does not take (a decoy, or the half it
  /// already holds read again): a cue distinct from a hold and from a refusal.
  Future<void> strayCode();

  /// Releases whatever the cues hold. A cue still sounding is allowed to finish.
  /// Safe to call more than once.
  Future<void> close();
}

/// Opens the cues for one dialog. Call it inside the tap that opens the dialog:
/// a browser starts audio only from a user gesture.
TemFeedback openTemFeedback() => impl.openTemFeedback();

/// Whether this build can make a sound at all.
bool get temFeedbackSupported => impl.temFeedbackSupported;
