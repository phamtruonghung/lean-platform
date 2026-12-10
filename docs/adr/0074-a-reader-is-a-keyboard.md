# 0074 — A plant reader is a keyboard, and the Platform reads it through a focused code field

- **Status:** accepted
- **Date:** 2026-12-10
- **Issue:** #703

## Context

ADR-0070 and ADR-0073 put the Sản lượng Screen on the phone's camera: a scan
session opens a preview, and a tem is finished when both of its DataMatrix symbols
have been read. The camera needs a secure context, a permission, a plugin and, on
glossy bags, luck with the light.

The plant also owns hardware readers, USB and Bluetooth. A reader set up as an HID
keyboard types the symbol it read in a burst no person can type and ends with
`Enter`. To a browser or a phone that is a keyboard. `AppScanField`
(`frontend/lib/widgets/app_scan_field.dart`) is already the Platform's code field
for exactly that behaviour.

## Decision

1. **A reader is an HID keyboard.** The Platform reads it through a focused
   `AppScanField` and nothing else. It never asks for a port, a driver or a
   WebSerial permission, and it has no code that opens one.
2. **The reader is an added choice next to the camera, not a replacement.** The
   Sản lượng Screen has an "Đầu đọc" selector above the two scan doors (`Bắt đầu
   quét thùng`, `Quét tiếp bao`) with **Camera** (default) and **Máy quét**. The
   choice is per device and remembered (`shared_preferences`, key `output.reader`).
3. **Both feed one session controller, so the rules exist once.** With **Máy quét**
   the same scan session opens, but the camera preview is replaced by a full-height
   focused code field. One `Enter` is one symbol. The two halves of a tem
   accumulate through `TemCapture` exactly as with the camera, inside the same
   hold window (ADR-0073). Phases, the `n / expected` counter, refusals, "already
   scanned", `Hủy quét`, cancel and completion are unchanged, and so is the server
   contract.
4. **A reader that loses focus says so.** If the field loses focus the session
   shows a visible notice, because a reader types into whatever has focus; tapping
   the surface focuses the field again.

## Consequences

- A serial-only reader (COM or virtual COM) is not supported by the app. It is
  reconfigured to HID at the reader, with its setup barcode. The Platform will not
  grow a port picker for it.
- Pairing a Bluetooth reader with a phone or computer is the operating system's
  job, done in its own settings, not the Platform's.
- It works on plain `http`, where the camera does not: no camera, permission,
  plugin, driver or secure context is needed.
- The camera's glare hint and torch button (ADR-0073 Decision 7) are camera aids
  and are not shown for the reader.
- The reader choice is a device preference, not a record: it is not stored on the
  server and does not follow the Account to another device.
