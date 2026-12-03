# 0073 — A tem is read in two deliberate steps, one symbol at a time

- **Status:** accepted
- **Date:** 2026-12-03
- **Issue:** #665

## Context

ADR-0070 put the output declaration on the camera and said a scan is finished
when **both** of a tem's DataMatrix symbols — the fields symbol (mã, lô,
quantity) and the identity symbol (the serial) — have been read. The dialogs
(`CameraPairScanDialog`, `CameraTemSessionDialog`) kept every payload of every
frame but handed the tem back only when the two halves had been seen while the
phone was held still: the copy said "hold the phone over the tem until both
codes are read".

The owner's report, 2026-12-03, on the live Sản lượng screen:

> *"Hiện tại … phần khai báo sản lượng đang gặp khó chổ quét 2 mã datamatrix cùng 1 lần, do nhãn được dán
> trên bao nên dễ bị hắt ngược ánh sáng. đồng thời đọc được 2 cái sẽ hơi khó, nhưng việc đọc 2 cái trên 1
> nhãn rất quan trọng, có cách nào quét 1 cái data matrix trước rồi xê camera sang quét cái id bao được
> không? nhưng phải có cơ chế để đủ 2 data matrix đó thì mới xong 1 nhãn, đủ hết nhãn của bao thì mới xong
> 1 thùng"*

The label is on a glossy bag. From the one angle where the big fields symbol
resolves, the small identity symbol is washed out by reflection, and the angle
that reads the identity loses the fields symbol. The operator wiggles, the two
halves land in different poses, no single frame holds both, and the dialog either
never completes or completes after a lucky pass. The rule (one tem is both
symbols) is right; the **capture protocol** — both in one hold — is what fails.

Two things are not the problem and are not changed: the server contract
(ADR-0070 Decision 1) and the carton rule (Decision 6).

## Decision

1. **A tem is read one symbol at a time, and the half already read is held.**
   The capture rule is one small camera-free class,
   `frontend/lib/platform/tem_capture.dart` (`TemCapture`), used by both dialogs
   so they cannot drift. Its state is `empty` -> `holdingFields` |
   `holdingIdentity` -> `complete`. A half is held through further frames, a lost
   focus, a moved camera and unrelated payloads (`Q1800`, `7194-3475-3A`); only an
   accepted tem, a cancel, `reset()` or the window clears it. The classification
   of a payload stays `LabelPair`'s.
2. **The hold is bounded: `TemCapture.holdWindow`, 45 seconds.** One named
   constant, not a number in a widget. A held half that is as old as the window
   is dropped, and the dialog says so in words a person can act on, naming the
   half that was held (`TemCapture.lastExpired`): "Hết thời gian giữ mã hàng — quét
   lại nhãn này từ đầu." when the fields symbol was held, "Hết thời gian giữ mã bao
   — quét lại nhãn này từ đầu." when the identity symbol was. The label restarts at
   step 1.
   Each dialog owns a `Timer` so a half that is never followed by another frame
   still expires on screen, and a test can expire it by pumping time.
3. **The order is symmetric; the prompt is not.** The owner's path is fields then
   identity, so step 1 asks for the fields symbol ("BƯỚC 1/2 — quét mã hàng
   (DataMatrix lớn)"). If the identity reads first (the person started on the
   small symbol, or the printed Code 128 `S…` resolved first) it is held and
   step 2/2 asks for the fields symbol. With the fields held, step 2/2 asks the
   person to move the phone to the bag symbol, 15–20 cm from the label, and shows
   the held mã, lô and quantity so a person sees which half was taken. The tem is
   handed back in canonical order `[fields, identity]` whichever was read first.
4. **The fast path is kept.** A label whose two symbols both resolve in one frame
   completes in that frame; the step prompts exist only while a half is missing.
5. **The server contract is unchanged.** Two reads are assembled on the client and
   posted as one request, `codes: [fields, identity]`. `LABEL_INCOMPLETE` on a
   half tem, the globally unique serial, and every refusal stay exactly as ADR-0070
   has them. No backend, route, parser, migration, permission code or endpoint
   changes. Both halves remain mandatory.
6. **The carton rule is untouched.** `expected_bags = ceil(carton quantity / bag
   size)` is fixed when the carton opens; the session ends only when the server
   answers `complete`, and `n / expected` is always the server's numbers, never a
   client counter. The hold is emptied after every posted tem, accepted or not:
   the next bag is a new label.
7. **Glare aids, kept small.** (a) A torch button on the preview's edge in both
   dialogs, only where the camera can switch a torch: on the web, the live video
   track must report `getCapabilities().torch === true` (switched with
   `applyConstraints({advanced: [{torch: on}]})`, in `tem_scan.js`, reached through
   `TemCamera.torchAvailable` / `toggleTorch`). The web path decides whether to
   show the button from `getCapabilities().torch` alone — it never flashes the
   light to probe — and calls `applyConstraints` only when the person toggles; on the native builds,
   `MobileScannerController` must report a torch state other than `unavailable`
   (`toggleTorch`). A device without it shows **no** button, never one that does
   nothing. (b) After 8 seconds (`TemCapture.glareHintAfter`) with no new
   read, the progress line adds a hint to tilt the phone 30–45° or change the
   direction of the light. (c) **The reader is not changed**: the 1280 px frame
   and the `GlobalHistogram` binarizer stay as ADR-0070 measured them — at
   `LocalAverage` the bag tem decodes nothing at any size, and an unmeasured
   change to the reader is out. Any second binarizer pass is a measured follow-up,
   not part of this decision.

### Expiry, exactly

- A held half whose age is **at least** `holdWindow` is dropped; younger is held.
- A payload that arrives with a stale hold is **discarded** along with it: the
  frame that finds the expired half is not paired with it, and is not taken as a
  new first half either. The label restarts from step 1. A frame that arrives
  after expiry therefore restarts the label and is itself discarded; the next
  frame is the first half.
- **Re-reading the held symbol does not refresh its age.** A camera left pointing
  at a symbol reads it many times a second, and that must not keep a stale half
  alive.
- A **different** symbol of the same kind replaces the held one, and its age
  starts again.

## Consequences

- **A held half cannot invent a bag.** Every bag of a batch carries the **same**
  fields payload — mã, lô and quantity are batch-level; the only per-object payload
  on a tem is the serial (`*ABAG-34X45*15986227*`, or the printed `S15986227`). A
  fields half held from bag *k* and paired with bag *k+1*'s identity therefore
  still records one physical bag with its batch's mã and lô and its own serial: no
  wrong row is possible inside a batch. Across batches the server already refuses:
  the bag's mã and lô must match an open carton of that pair (ADR-0070 Decision 6,
  ADR-0071's per-Employee amendment), and a serial is globally unique. The window
  is what keeps "inside a batch" true in practice; the server stays the authority
  that a half-read tem cannot pass.
- A hurried operator pays about one extra second per label: the fast path still
  completes a label that resolves in one frame, so the cost falls only on the
  labels that used to fail.
- The torch and the hint are aids, not guarantees. Whether a given phone has a
  torch the browser will let a page switch is a property of the device; on the
  web it is Chrome on Android that exposes it, and a phone without it simply has
  no button.
- The web camera is still the Platform's own code, which `flutter test` cannot
  execute. What is tested is the rule (`TemCapture`) and both dialogs driven from
  a frame stream; the dialogs have no test seam for a fake camera, so the torch's
  appearing and toggling is not covered at that level — only that a dialog with no
  camera of its own shows no torch button.
- The hold is a client rule. A server-side hold (so a half survives a reload)
  would need its own endpoint and is a separate decision, not part of this one.
