# Peek — face unlock for macOS (design)

Approved 2026-11-28. Working name: **Peek**.

## Goal

Personal menu-bar app that unlocks the Mac with a face scan from the built-in webcam, with a
Dynamic-Island-style UI in the notch. Built without Xcode (SwiftPM + `build.sh`).
Based on selected parts of [Glance](https://github.com/jonnyoo/glance) (MIT, attribution kept).

Scope:
- **MVP:** lock screen (after sleep / lock / screensaver).
- **Phase 2:** system password dialogs (SecurityAgent "enter your password to allow this").
- Out of scope: sudo/PAM, FileVault boot login, in-app Touch ID prompts (impossible).

## Architecture

Single LSUIElement menu-bar process (option A). The user session keeps running while the screen
is locked, so one process can own camera, recognition, island UI and keystroke injection.

| Module | Responsibility | Source |
|---|---|---|
| Camera | AVCaptureSession, frames | Glance |
| Vision | Face detection, 5-point landmarks, yaw/pitch, quality; **CPU fallback + surfaced errors** | Glance + fix |
| Recognition | Alignment, ArcFace 512-d embedding, cosine match | Glance |
| Liveness | Micro-motion, glare, device bezel; Light / Heavy | Glance |
| Vault | Encrypted password + embeddings | New |
| Unlocker | Types password via CGEvent (Accessibility) | Glance |
| Triggers | Lock/wake notifications; later SecurityAgent window watcher | Glance + new |
| Island | Notch window above lock screen (private SkyLight), SwiftUI animations | Glance, UI rewritten |
| App | Menu bar, onboarding, settings | New, simplified |

Dropped from Glance: Sparkle, Face Lab, large settings UI, mp4 animations.

## Flows

- **Onboarding (in the island):** permissions (Camera, Accessibility) → 9-pose face scan with a
  progress ring → Mac password → Touch ID confirm.
- **Lock screen:** lock/wake → island expands, scans → match + liveness → checkmark, type password.
  Failure → shake; retry on hover or Space. Notchless Macs get a pill.
- **System dialog (phase 2):** SecurityAgent window appears → scan → type password into it.
  On mismatch the dialog is untouched.

## Security & storage

- Secure Enclave P256 key via CryptoKit with `biometryCurrentSet` access control. Key blob stored
  in `~/Library/Application Support/Peek` — no keychain entitlements required.
- ECDH-derived symmetric key encrypts (AES-GCM) the password and face embeddings. No images stored.
- **Session:** Touch ID unwraps the key; kept in memory until a timeout (default 8h). After that the
  island asks for Touch ID again (not possible from the lock screen — same as Glance).
- Password change detected (unlock attempt didn't unlock) → prompt to re-enter.

## Build & signing

- SwiftPM executable + `build.sh` assembling `Peek.app` (Info.plist, resources, icon).
- ArcFace `.mlpackage` compiled once by a script via `MLModel.compileModel` (no Xcode needed).
- Self-signed "Peek Dev" code-signing certificate so TCC permissions survive rebuilds.

## Error handling

No silent failures. The island always shows the current blocking reason ("No face", "Move closer",
"Tilt head down", "Vision ANE error → CPU"). `os.Logger` everywhere. Hidden diagnostics mode with
live values (the `enroll_diag` tool built into the app).

## Testing

- Unit tests for pure logic: pose matching, embedding comparison, Vault crypto, liveness scoring on
  recorded values.
- Manual checklist: lock, sleep, screensaver, external display, phone photo (must fail), other face.

## Milestones

1. **Risk spike:** Secure Enclave key in a self-signed build; window above lock screen; typing the
   password on the lock screen.
2. Core: camera + recognition + Vault, debug window.
3. Onboarding in the island.
4. Lock-screen unlock — MVP.
5. Liveness Light/Heavy.
6. Phase 2: system password dialogs.

## Risks

- Lock-screen overlay relies on private SkyLight API; a macOS update may break it (unlock still
  works, just without UI).
- SecurityAgent dialogs are fragile; typing may fail for some.
- If the Secure Enclave key fails without entitlements: free Apple ID signing via Xcode, or plain
  Keychain storage.

## Milestone 1 results (2026-11-28) — all passed

Spike app: `Spike/` (built with `scripts/bundle.sh Spike PeekSpike dev.peek.spike`).

| Risk | Result |
|---|---|
| Secure Enclave key, self-signed build, no entitlements | ✅ CryptoKit SE key with `biometryCurrentSet`; vault written with no prompt; one Touch ID unwraps (176 ms); same `LAContext` unwraps again with no prompt (11 ms) |
| Window visible on the lock screen | ✅ SkyLight space delegation works on macOS 15.7.3 |
| Typing password on the lock screen | ✅ CGEvent at HID tap, Accessibility granted; unlocked 3.6 s after lock (3 s delay + typing) |
| Stable signing without Xcode | ✅ self-signed "Peek Dev" identity; DR = `certificate leaf = H"…"`, TCC grants survive rebuilds |

Also known from diagnostics: Vision's ANE path fails on this Mac → CPU fallback is mandatory.

## Milestone 2 results (2026-11-28) — passed

Debug window over the core (`scripts/build-peek.sh`, tests `scripts/test.sh`, 13 passing).

- Vision on CPU after ANE failure: detection 104–139 ms, ArcFace 6 ms, ~9 analyses/s.
- Live frame: width 21–26%, quality 0.46–0.48, 5-point alignment.
- 6 enrolled samples → own-face similarity: centroid 0.914, best sample 0.907 (threshold 0.66).
- Vault: created with Touch ID, password + samples stored, session survives until expiry.
- Lesson: hardened runtime needs `com.apple.security.device.camera`, otherwise TCC denies silently.
- Not yet measured: impostor / photo similarity → do in milestone 5 (liveness).

## Milestones 3–6 status (2026-11-29)

- M3 onboarding in the dark island — passed (user: "дизайн шикарный").
- M4 lock-screen unlock — passed. Wake auto-scans; manual lock arms (hover/click scans).
- M5 liveness — implemented (Glance cues, Heavy default, Light/Off in menu); awaiting user test.
- M6 system prompts — implemented (AX focus on SecurityAgent/coreautha secure field); awaiting user test.
- Proposed next: Telegram alert with photo on a clear stranger (similarity < 0.40 for 2 s) and a
  "touch any key at the lock screen → scan" trigger via HID idle time.
