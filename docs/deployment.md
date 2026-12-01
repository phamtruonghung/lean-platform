# Deployment notes

How a push reaches the plant — the self-hosted runner, `deploy/`, migrations
before containers, automatic rollback — is described in the
[README's Deployment section](../README.md#deployment). This file holds what a
reader goes looking for *after* that: behaviour that differs between the browser
a Screen is developed in and the browser on the floor.

## The camera needs a secure context

`AppCameraScan` opens a real camera through the browser's media-capture API, and
a browser grants that only to a **secure context**: an `https://` page,
`localhost`, or a `file://` document. The shop's own LAN address
`http://192.168.15.164` is none of those. Chromium does not merely refuse the
camera there — it removes `navigator.mediaDevices` from the page entirely, so
`mobile_scanner` reports the same `unsupported` it reports for a browser too old
to have the API, and the dialog used to blame the browser. Nothing in the client
can lift that; it is the address, not the machine. To scan a code with a camera,
open `https://192.168.15.164` from a device that trusts the plant root CA (the
LAN edge serves the same app over TLS), or
`https://relats-lean-platform.digitalciapp.com` from anywhere; on the plain-`http`
LAN address, type the code or use the shop-floor reader. The dialog now names the
case that actually holds, by asking `window.isSecureContext` and
`navigator.mediaDevices` before it builds a scanner at all
(`frontend/lib/platform/camera_availability.dart`).
