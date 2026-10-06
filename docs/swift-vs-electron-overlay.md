# Native Swift/AppKit vs Electron for a Transparent Click-Through Annotation Overlay — Evidence-Based Evaluation

> Research report (2026-07-16) evaluating whether a native Swift/AppKit macOS app can fully replace the current Electron app for this project's overlay. Verdict: **yes — meets or exceeds**. Details and sources below.

**Scope:** Can a native Swift/AppKit macOS app fully replace the current Electron app (transparent, always-on-top, click-through overlay; strokes arrive over the network from an iPad; overlay must appear in screen shares)?

**Method note:** Electron claims were verified directly against `electron/shell/browser/native_window_mac.mm` (main branch) and Chromium source; Apple claims against Apple docs, the macOS 26.5 SDK headers on this machine (`MacOSX.sdk`, Xcode), Apple Developer Forums, and TN3179. Anything not verifiable is marked **UNVERIFIED**.

---

## 1. Parity table

Electron implements every one of these features by calling the same AppKit APIs a Swift app would call directly. Line numbers refer to [electron/shell/browser/native_window_mac.mm (main)](https://github.com/electron/electron/blob/main/shell/browser/native_window_mac.mm).

| Electron feature | What Electron actually calls (verified in source) | Native AppKit equivalent | Status | Source |
|---|---|---|---|---|
| `transparent: true`, `frame: false` | `[window_ setBackgroundColor:[NSColor clearColor]]` (~L273), `[window_ setOpaque:NO]` (~L297), borderless style mask | `styleMask = [.borderless]`, `isOpaque = false`, `backgroundColor = .clear` | **Parity** (identical calls) | [native_window_mac.mm](https://github.com/electron/electron/blob/main/shell/browser/native_window_mac.mm) |
| `hasShadow: false` | `[window_ setHasShadow:has_shadow]` (~L1173) | `window.hasShadow = false` | **Parity** | same |
| `setAlwaysOnTop(true, "screen-saver")` | `level = NSScreenSaverWindowLevel` (~L931–932) | `window.level = .screenSaver` (or `.statusBar`) | **Parity** | same |
| `setVisibleOnAllWorkspaces(true, {visibleOnFullScreen: true})` | `NSWindowCollectionBehaviorCanJoinAllSpaces` + `NSWindowCollectionBehaviorFullScreenAuxiliary` (~L1349–1351) **plus `Browser::Get()->DockHide()`** — source comment: "In order for NSWindows to be visible on fullscreen we need to invoke app.dock.hide() since Apple changed the underlying functionality of NSWindows starting with 10.14" (~L1337–1347) | `collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]` + `NSApp.setActivationPolicy(.accessory)` (or `LSUIElement` in Info.plist). Apple: fullScreenAuxiliary = "The window displays on the same space as the full screen window." macOS 13+ adds `.canJoinAllApplications`, which the SDK header says "should commonly be used for floating windows and system overlays" | **Parity, arguably better** — accessory policy is the natural design for a menu-bar overlay app; `.canJoinAllApplications` is a purpose-built overlay flag Stage-Manager-aware | [native_window_mac.mm](https://github.com/electron/electron/blob/main/shell/browser/native_window_mac.mm), [fullScreenAuxiliary docs](https://developer.apple.com/documentation/appkit/nswindow/collectionbehavior-swift.struct/fullscreenauxiliary), macOS 26 SDK `NSWindow.h` |
| `setIgnoreMouseEvents(true, {forward: true})` | `[window_ setIgnoresMouseEvents:ignore]` (~L1223); `forward` is just `[window_ setAcceptsMouseMovedEvents:forward]` (~L1869–1871) | `window.ignoresMouseEvents = true/false` toggled between draw/edit modes | **Parity, better in practice** — `forward` exists only so the Chromium renderer can emulate CSS hover; a native app doesn't need it (strokes come from the iPad). Electron's forward mode has open macOS bugs: [#27017](https://github.com/electron/electron/issues/27017), [#26718](https://github.com/electron/electron/issues/26718) | [ignoresMouseEvents docs](https://developer.apple.com/documentation/appkit/nswindow/ignoresmouseevents) |
| Overlay captured by Zoom/Meet/OBS | Electron windows are capturable by default; `setContentProtection` toggles `sharingType` (~L1231–1238) | Default `NSWindow.sharingType`. macOS 26 SDK `NSWindow.h`: "The default sharing type is `NSWindowSharingReadOnly`, which means other processes can read the window content (eg. for window capture)". Modern capturers (ScreenCaptureKit-based: Zoom, OBS, QuickTime) capture composited display output; on macOS 15+ even `sharingType = .none` is ignored by ScreenCaptureKit | **Parity** — just don't set `.none`; overlay is real screen pixels either way | macOS 26 SDK header; [tauri#14200](https://github.com/tauri-apps/tauri/issues/14200) |
| `globalShortcut` | Chromium's `global_accelerator_listener_mac.mm` calls Carbon `RegisterEventHotKey` (verified at [chromium source L255](https://github.com/chromium/chromium/blob/main/ui/base/accelerators/global_accelerator_listener/global_accelerator_listener_mac.mm)) | The **identical** Carbon `RegisterEventHotKey`, directly or via [sindresorhus/KeyboardShortcuts](https://github.com/sindresorhus/KeyboardShortcuts). No Accessibility permission needed either way | **Parity** (literally the same syscall path) | Chromium source; [KeyboardShortcuts](https://github.com/sindresorhus/KeyboardShortcuts) |
| Tray icon + menu | Electron `Tray` on macOS is an `NSStatusItem` (`shell/browser/ui/tray_icon_cocoa.h`: "Electron custom view for NSStatusItem") | `NSStatusItem` + `NSMenu` directly | **Parity** | [tray_icon_cocoa.h](https://github.com/electron/electron/blob/main/shell/browser/ui/tray_icon_cocoa.h) |
| Edit-mode drag/resize of overlay rect | Frameless-window drag via CSS `-webkit-app-region`; Electron's own docs list "Transparent windows are not resizable" as a limitation | `window.performDrag(with:)` (`performWindowDragWithEvent:`, macOS 10.11+, verified in SDK header), `isMovableByWindowBackground`, custom edge-tracking for resize | **Better native** — full control, no documented resizing limitation | macOS 26 SDK `NSWindow.h`; [Electron custom-window-styles docs](https://www.electronjs.org/docs/latest/tutorial/custom-window-styles) |

**Bottom line for parity:** every overlay-critical Electron feature is a thin wrapper over the exact AppKit API a Swift app would use. There is no capability in the current app that Electron gets from Chromium that AppKit lacks.

---

## 2. Known AppKit pitfalls and mitigations

1. **Borderless windows can't become key/main by default.** Apple: "A window that uses `NSWindowStyleMaskBorderless` can't become key or main, unless the value of `canBecomeKey` or `canBecomeMain` is `true`." Required for edit mode to receive clicks/keys. *Mitigation:* subclass `NSWindow`, override `canBecomeKey` (and `canBecomeMain` if needed). ([Apple docs](https://developer.apple.com/documentation/appkit/nswindow/stylemask-swift.struct/borderless), [CocoaDev](https://cocoadev.github.io/BorderlessWindow/))
2. **No system drag/resize chrome on borderless windows.** *Mitigation:* `performDrag(with:)` hands dragging to the WindowServer (participates in Spaces switching correctly, per the SDK header comment); resize = a few tracking-area edge handlers. Note Electron is *worse* here (docs: transparent windows not resizable).
3. **`ignoresMouseEvents` is whole-window.** Per-region click-through requires mode toggling — exactly the same model the Electron app already uses, so no regression. *Mitigation:* global hotkey toggles draw/edit, as today.
4. **Floating over fullscreen apps requires accessory activation policy.** Verified from Electron's own source comment (10.14+ behavior change; Electron calls `dock.hide()`). *Mitigation:* `LSUIElement = YES` / `NSApp.setActivationPolicy(.accessory)` — natural for a menu-bar app. For Stage Manager, macOS 13+ `.canJoinAllApplications` is explicitly documented in the SDK header for "floating windows and system overlays."
5. **Screen-share capture:** default `sharingType = .readOnly` means the overlay **is** captured — nothing to do. Do not set `.none`. (macOS 26 SDK header quote above.)
6. **No screen-recording (TCC) permission is needed.** The macOS Sequoia monthly permission prompts apply to apps that *capture* the screen (ScreenCaptureKit/CGWindowList users — "ScreenFlow, CleanShot X… video conferencing apps"); an overlay that only draws its own window invokes no capture API and triggers no prompt. Presentify ships this exact model through the Mac App Store (sandboxed). One caveat: features that *track the global mouse cursor* would need Accessibility/Input Monitoring — irrelevant here since strokes come from the iPad. ([MacRumors](https://www.macrumors.com/2024/08/15/macos-sequoia-screen-recording-app-permissions/), [9to5Mac](https://9to5mac.com/2024/08/06/macos-sequoia-screen-recording-privacy-prompt/))
7. **RegisterEventHotKey regressions exist but are managed:** macOS 15.0–15.1 broke Option-only modifier hotkeys ([FB15168205](https://github.com/feedback-assistant/reports/issues/552)); KeyboardShortcuts shipped a fix for 15.2 (Dec 2024). Modifier-only shortcuts (e.g., double-tap Ctrl) can't be registered via this API at all. *Mitigation:* use the maintained package; stick to normal key+modifier combos.
8. **Local network privacy (macOS 15+):** per [TN3179](https://developer.apple.com/documentation/technotes/tn3179-understanding-local-network-privacy), *listening* for incoming TCP / receiving unicast UDP does **not** trigger the prompt; Bonjour advertising/browsing **does**. Stack-neutral — Electron hits the same TCC gate.
9. **macOS 26 Tahoe churn (see §7):** the 26.3 RC borderless-window regression is the live risk — but it is at the AppKit/WindowServer layer, so it hits Electron's transparent windows equally.

---

## 3. Performance: Metal/ProMotion vs the Chromium compositor

**Native path (verified against the macOS 26 SDK on this machine):**
- `CADisplayLink` is available on macOS 14+ via `NSView.displayLink(target:selector:)` (SDK: `CADisplayLink.h` `API_AVAILABLE(macos(14.0))`; `NSView.h` L616). `CVDisplayLink` is deprecated (macOS 15 deprecation warnings; e.g. [yabai#2382](https://github.com/koekeishiya/yabai/issues/2382)).
- `CAMetalDisplayLink` is macOS 14+ (SDK header verified) and is Apple's recommended path for "pacing rendering with minimal input latency" with `preferredFrameRateRange` — i.e., full 120 Hz ProMotion with adaptive rates: [Achieving smooth frame rates with a Metal display link](https://developer.apple.com/documentation/metal/achieving-smooth-frame-rates-with-a-metal-display-link), [WWDC21 "Optimize for variable refresh rate displays"](https://developer.apple.com/videos/play/wwdc2021/10147/).
- For this app's workload (a few stroke paths), even plain `CAShapeLayer`/Core Graphics in a layer-backed view is likely sufficient; CAMetalLayer is the headroom option, not a requirement. (Assessment, not a sourced benchmark.)

**Electron/Chromium path:**
- ProMotion support in Chromium is a long-running umbrella bug: [crbug 40202100 "New Mac: Support for ProMotion display"](https://issues.chromium.org/issues/40202100); [crbug 40263597](https://issues.chromium.org/issues/40263597) reports Chromium-based browsers running at 60 Hz where Chrome runs 120; [crbug 40215853](https://issues.chromium.org/issues/40215853) "Adaptive 120hz ProMotion very buggy." Electron's exact current frame-rate behavior on ProMotion Macs: **UNVERIFIED** (no authoritative Electron statement found), but it inherits Chromium's compositor.
- Transparent-window costs are documented in Electron's tracker: [#8790 constant renderer CPU with transparent windows](https://github.com/electron/electron/issues/8790), [#28439 full-size transparent overlay causing lag](https://github.com/electron/electron/issues/28439), [#5971 GPU spikes on transparent windows](https://github.com/electron/electron/issues/5971), [#48064 transparency/click-through breakage with GPU compositing off](https://github.com/electron/electron/issues/48064). (Several are Windows/Linux-centric; treat as evidence of fragility, not a universal macOS penalty.)
- Electron's docs list hard limitations of transparent windows: no click-through of transparent areas (except the API), not resizable, transparency breaks with DevTools open ([docs](https://www.electronjs.org/docs/latest/tutorial/custom-window-styles)). Offscreen rendering (not used here) is capped at 60 fps ([docs](https://www.electronjs.org/docs/latest/tutorial/offscreen-rendering)).
- Structural overhead: an Electron overlay carries browser + GPU + renderer processes to draw a few strokes; a native app is one process. (Uncontroversial architecture fact; no specific MB/CPU numbers claimed — **UNVERIFIED quantitatively**.)

**Conclusion:** native has a strictly better ceiling (120 Hz ProMotion pacing with `CAMetalDisplayLink`, minimal input-to-photon latency) and a smaller floor (no multi-process baseline). Chromium's compositor is good, but 120 Hz on macOS has a documented history of being capped/buggy.

---

## 4. perfect-freehand Swift port findings

- Original: [steveruizok/perfect-freehand](https://github.com/steveruizok/perfect-freehand) — MIT, 5,630 stars, still active (pushed 2026-04).
- Swift ports found (GitHub API search, July 2026 — the complete set):
  - [overlair/perfect-freehand-swift](https://github.com/overlair/perfect-freehand-swift) — SwiftPM package with Sources/Tests/Example; 2 stars, last push 2025-03, **no license file** (legally unusable as-is).
  - [overlair/perfect-freehand-ios](https://github.com/overlair/perfect-freehand-ios) — 4 stars, last push 2022, **no license**.
- Not Swift: [adil192/perfect_freehand](https://github.com/adil192/perfect_freehand) (Dart/Flutter, actively maintained, used by the Saber app), official [Dart port](https://github.com/steveruizok/perfect-freehand-dart), [Python port (BigBlueButton)](https://github.com/bigbluebutton/perfect-freehand-python), [Rust port](https://github.com/sibaiper/perfect_freehand).
- **No maintained, licensed Swift port exists.** Porting is realistic but measured against the actual size (main branch): `getStroke.ts` 25 + `getStrokePoints.ts` 150 + `getStrokeOutlinePoints.ts` 455 lines, plus ~285 lines of trivial vector helpers — **~630 lines of algorithm (~930 with helpers), not ~300 as commonly claimed**. It's pure geometry (no DOM/deps), MIT-licensed, and has been ported to 3+ languages already, which is strong evidence of portability. Budget 1–3 days including tests against reference outputs.

---

## 5. Existence proof: real native apps built exactly this way

- **[Presentify](https://presentifyapp.com/)** ([Mac App Store](https://apps.apple.com/us/app/presentify-screen-annotation/id1507246666)) — native menu-bar app; "draw even when other applications are running in full-screen mode"; featured by Apple; distributed via the sandboxed Mac App Store. The strongest proof that this exact window model works within even the strictest constraints.
- **[ScreenBrush](https://www.macupdate.com/app/mac/60029/screenbrush)** — draws over fullscreen apps, spotlight, shapes.
- **[Ink2Go](https://apps.apple.com/us/app/ink2go/id413610320)** — long-standing (since ~2011) screen annotation + recording; appears unmaintained (v1.9.2, site copyright ends 2018) — proof of longevity, not of current maintenance.
- **Open source (Swift/AppKit, code inspectable):** [07JP27/ZoomacIt](https://github.com/07JP27/ZoomacIt) (native menu-bar ZoomIt-style draw-on-screen, 32 stars, active 2026), plus several small Swift+AppKit annotators (e.g. [leevigong/gzuk](https://github.com/leevigong/gzuk), [chiuweilun1107/ScreenPen](https://github.com/chiuweilun1107/ScreenPen)).
- **Zoom's own annotation overlay:** how Zoom implements sharer-side annotation internally is **UNVERIFIED** — no public source confirms it's an NSWindow overlay; do not lean on it as evidence.
- Epic Pen is Windows-first; its macOS availability was not verified — **UNVERIFIED**, excluded.

---

## 6. Where Electron genuinely wins

1. **Cross-platform future.** If Windows/Linux support is ever wanted, Swift/AppKit is a dead end; the Electron overlay techniques mostly transfer.
2. **Iteration speed and ecosystem.** Hot reload, DevTools (though DevTools breaks window transparency per Electron docs), and — most concretely — **using perfect-freehand from npm as-is** instead of owning a port. The 2D canvas ecosystem (smoothing, replay, serialization) is richer than Swift's.
3. **Existing working code.** The current app already ships; a rewrite re-derives solved problems (WebSocket/stroke protocol, coordinate mapping, tray UX).
4. **Team skills.** JS/TS knowledge transfers; AppKit expertise (responder chain, layer-backing, window server quirks) is a real learning cost.
5. **Not an Electron win, despite appearances — distribution:** *both* stacks need a $99/yr Apple Developer Program membership, Developer ID signing, and notarization to distribute outside the App Store, and macOS Sequoia removed the Control-click Gatekeeper bypass ([Apple](https://developer.apple.com/news/?id=saqachfa), [notarization docs](https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution), [Developer ID](https://developer.apple.com/developer-id/)). For a self-built personal tool this is moot on your own machine (locally built apps aren't quarantined). Electron's `electron-builder` automates notarization, but so does Xcode — a wash.
6. **Maintenance surface nuance:** AppKit churn is real (CVDisplayLink deprecation, Sequoia hotkey regression, Tahoe styleMask regressions) — but the Tahoe window regressions hit Electron's NSWindows identically, while Electron *adds* Chromium's ~8-week major-version treadmill on top.

---

## 7. macOS 26 Tahoe specifics

- **Confirmed regression, directly on point:** macOS **26.3 RC** broke custom-styleMask/borderless windows — `.styleMask.remove(.titled)` made windows unresizable/non-responsive, and transparent full-screen overlay windows began intercepting mouse events across their whole area, "seriously affect[ing] apps using custom NSWindows including OSD/HUD apps." Apple Frameworks engineer acknowledged it (FB21879057, FB21879511); **fixed in the 26.3 public release**; a user report says it **resurfaced in the 26.4 beta** ([Apple Developer Forums thread 814798](https://developer.apple.com/forums/thread/814798)). Because it's in AppKit/WindowServer, Electron overlays were equally exposed — this is an *OS* risk, not a *stack* risk.
- The macOS 26.5 SDK (verified locally, macOS 26.5.2) still ships `NSScreenSaverWindowLevel`, `ignoresMouseEvents`, `sharingType` (default `.readOnly`), `.canJoinAllSpaces`, `.fullScreenAuxiliary`, and `.canJoinAllApplications` unchanged — the whole overlay API surface remains current and non-deprecated on Tahoe.
- No Tahoe-specific change to always-on-top levels or window capture defaults was found beyond the above (searched; **nothing further verified**).

---

## Final verdict

**Yes — native Swift/AppKit meets or exceeds Electron for this specific overlay, and the parity claim is unusually strong because it's not analogical: Electron's own source shows it implements every required feature (`clearColor`/`setOpaque:NO`, `NSScreenSaverWindowLevel`, `canJoinAllSpaces + fullScreenAuxiliary + dock-hide`, `setIgnoresMouseEvents`, Carbon `RegisterEventHotKey`, `NSStatusItem`) by calling exactly the AppKit APIs the Swift app would call directly.** Going native removes the Chromium middleman (multi-process overhead, documented transparent-window fragility, historically capped/buggy 120 Hz on macOS) and unlocks `CAMetalDisplayLink`-paced ProMotion rendering, while requiring no screen-recording or Accessibility permissions — a model proven in shipping products (Presentify, ScreenBrush) including under Mac App Store sandboxing.

The top 3 real risks:

1. **macOS release churn** — Tahoe 26.3 RC briefly broke exactly this window type and the 26.4 beta may have re-broken it, so betas must be tested (though Electron shares this risk 1:1).
2. **Owning the ink algorithm** — no maintained, licensed Swift port of perfect-freehand exists, so ~630–930 lines of MIT geometry must be ported and kept visually consistent with the iPad side.
3. **Rewrite cost and platform lock-in** — working networking/canvas/tray code gets re-implemented in a single-platform stack with slower iteration; only worth it if macOS-only is a settled decision.
