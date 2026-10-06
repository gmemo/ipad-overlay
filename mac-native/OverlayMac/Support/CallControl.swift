import AppKit
import ApplicationServices
import Carbon.HIToolbox
import CoreMediaIO

// App-aware call controls: detects the active call app and forwards its
// mic/camera/raise-hand keyboard shortcut via CGEvent. Zoom and Teams are
// detected by bundle id; Google Meet by the focused window title of a
// frontmost browser (which, like posting keystrokes, needs the Accessibility
// permission).
enum CallAction: String {
    case mic, cam, hand
}

struct CallShortcut {
    let keyCode: CGKeyCode
    let flags: CGEventFlags
}

enum CallApp: String, CaseIterable {
    case zoom, teams, meet

    var label: String {
        switch self {
        case .zoom: "Zoom"
        case .teams: "Teams"
        case .meet: "Meet"
        }
    }

    var bundleIds: [String] {
        switch self {
        case .zoom: ["us.zoom.xos"]
        case .teams: ["com.microsoft.teams2", "com.microsoft.teams"]
        case .meet: []  // lives in a browser tab
        }
    }

    func shortcut(for action: CallAction) -> CallShortcut {
        switch (self, action) {
        case (.zoom, .mic): CallShortcut(keyCode: CGKeyCode(kVK_ANSI_A), flags: [.maskCommand, .maskShift])
        case (.zoom, .cam): CallShortcut(keyCode: CGKeyCode(kVK_ANSI_V), flags: [.maskCommand, .maskShift])
        case (.zoom, .hand): CallShortcut(keyCode: CGKeyCode(kVK_ANSI_Y), flags: [.maskAlternate])
        case (.teams, .mic): CallShortcut(keyCode: CGKeyCode(kVK_ANSI_M), flags: [.maskCommand, .maskShift])
        case (.teams, .cam): CallShortcut(keyCode: CGKeyCode(kVK_ANSI_O), flags: [.maskCommand, .maskShift])
        case (.teams, .hand): CallShortcut(keyCode: CGKeyCode(kVK_ANSI_K), flags: [.maskCommand, .maskShift])
        case (.meet, .mic): CallShortcut(keyCode: CGKeyCode(kVK_ANSI_D), flags: [.maskCommand])
        case (.meet, .cam): CallShortcut(keyCode: CGKeyCode(kVK_ANSI_E), flags: [.maskCommand])
        case (.meet, .hand): CallShortcut(keyCode: CGKeyCode(kVK_ANSI_H), flags: [.maskCommand, .maskControl])
        }
    }
}

@MainActor
final class CallControl {
    struct Detected: Equatable {
        let app: CallApp
        let pid: pid_t
    }

    private static let browserBundles: Set<String> = [
        "com.apple.Safari", "com.google.Chrome", "com.microsoft.edgemac",
        "company.thebrowser.Browser", "org.mozilla.firefox", "com.brave.Browser",
        "com.vivaldi.Vivaldi",
    ]

    var axTrusted: Bool {
        AXIsProcessTrusted()
    }

    // Triggers the system Accessibility dialog on first call.
    func requestAX() {
        let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true]
        AXIsProcessTrustedWithOptions(opts as CFDictionary)
    }

    // Detected means *in a call*, not merely running: a meeting-titled window
    // exists (AX) or the mic is capturing (micActive, from CoreAudio) — call
    // apps hold the mic stream open even while soft-muted. Meet is only
    // detectable while its browser tab is frontmost.
    func detect(micActive: Bool) -> Detected? {
        let apps = NSWorkspace.shared.runningApplications

        if let front = apps.first(where: { $0.isActive }), let meet = meetIn(front) {
            return meet
        }
        var running: [Detected] = []
        for app in CallApp.allCases where !app.bundleIds.isEmpty {
            if let match = apps.first(where: {
                guard let id = $0.bundleIdentifier else { return false }
                return app.bundleIds.contains(id)
            }) {
                running.append(Detected(app: app, pid: match.processIdentifier))
            }
        }
        // A meeting window is the strongest signal; the mic breaks ties only
        // among running call apps.
        if let hit = running.first(where: { Self.hasMeetingWindow(pid: $0.pid) }) {
            return hit
        }
        if micActive {
            return running.first
        }
        return nil
    }

    func perform(_ action: CallAction, on detected: Detected) {
        guard axTrusted else {
            requestAX()
            return
        }
        lastAction = Date()
        let shortcut = detected.app.shortcut(for: action)
        post(shortcut, to: detected.pid)
    }

    // MARK: - App mic state (accessibility)

    // The app's own mute state, read from its accessibility tree: Teams
    // exposes a "Mute mic"/"Unmute mic" button in the meeting window, Zoom a
    // ⌘⇧A menu item whose title flips. The found element is cached; a failed
    // read invalidates it and a bounded re-search runs with a backoff so the
    // 2s poll stays cheap. nil = unknown (tile stays neutral).
    private var micElement: AXUIElement?
    private var micElementPid: pid_t = 0
    private var lastMicSearch = Date.distantPast
    private var lastAction = Date.distantPast

    func appMicMuted(for detected: Detected) -> Bool? {
        guard axTrusted else { return nil }
        if micElementPid != detected.pid {
            micElement = nil
            micElementPid = detected.pid
        }
        if let cached = micElement, let muted = Self.mutedFromMicLabel(Self.label(of: cached)) {
            return muted
        }
        micElement = nil
        guard Date().timeIntervalSince(lastMicSearch) > 3 else { return nil }
        lastMicSearch = Date()
        switch detected.app {
        case .teams:
            // Walking Teams' whole tree while it idles in chat is wasted work —
            // only search when a meeting window exists or the user just acted.
            guard Self.hasMeetingWindow(pid: detected.pid)
                    || Date().timeIntervalSince(lastAction) < 120 else { return nil }
            micElement = Self.findTeamsMicButton(pid: detected.pid)
        case .zoom:
            micElement = Self.findZoomMicMenuItem(pid: detected.pid)
        case .meet:
            return nil
        }
        guard let el = micElement else { return nil }
        return Self.mutedFromMicLabel(Self.label(of: el))
    }

    // "Unmute…" means currently muted; "Mute…" means currently live.
    private static func mutedFromMicLabel(_ label: String) -> Bool? {
        let l = label.lowercased()
        if l.contains("unmute") || l.contains("reactivar") || l.contains("activar micr") {
            return true
        }
        if l.contains("mute") || l.contains("silenciar") || l.contains("desactivar micr") {
            return false
        }
        return nil
    }

    private static func isMicLabel(_ label: String) -> Bool {
        let l = label.lowercased()
        return (l.contains("mute") && l.contains("mic"))
            || l.contains("micrófono") || l.contains("microfono")
    }

    private static func findTeamsMicButton(pid: pid_t) -> AXUIElement? {
        let appEl = AXUIElementCreateApplication(pid)
        // Electron/Chromium only builds its AX tree once a client asks for it.
        AXUIElementSetAttributeValue(appEl, "AXManualAccessibility" as CFString, kCFBooleanTrue)
        AXUIElementSetAttributeValue(appEl, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue)

        // Search windows sequentially, meeting windows first, so a huge chat
        // tree can't starve the window that actually hosts the call controls.
        let windows = self.windows(of: appEl)
            .sorted { isMeetingWindow($0) && !isMeetingWindow($1) }
        var budget = 3500
        for window in windows {
            if let hit = micButtonSearch(window, budget: &budget) { return hit }
            if budget <= 0 { break }
        }
        return nil
    }

    private static func micButtonSearch(_ root: AXUIElement, budget: inout Int) -> AXUIElement? {
        var queue: [(AXUIElement, Int)] = [(root, 0)]
        while !queue.isEmpty, budget > 0 {
            let (el, depth) = queue.removeFirst()
            budget -= 1
            if string(el, kAXRoleAttribute) == "AXButton", isMicLabel(label(of: el)) {
                return el
            }
            if depth < 40 {
                for child in children(el) { queue.append((child, depth + 1)) }
            }
        }
        return nil
    }

    private static func windows(of appEl: AXUIElement) -> [AXUIElement] {
        var winRef: CFTypeRef?
        AXUIElementCopyAttributeValue(appEl, kAXWindowsAttribute as CFString, &winRef)
        return (winRef as? [AXUIElement]) ?? []
    }

    private static func hasMeetingWindow(pid: pid_t) -> Bool {
        windows(of: AXUIElementCreateApplication(pid)).contains(where: isMeetingWindow)
    }

    private static func isMeetingWindow(_ window: AXUIElement) -> Bool {
        let title = (string(window, kAXTitleAttribute) ?? "").lowercased()
        return title.contains("meeting") || title.contains("reunión") || title.contains("call")
            || title.contains("llamada")
    }

    // Zoom's Meeting menu carries the mute item with the ⌘⇧A shortcut — a
    // language-independent way to find it.
    private static func findZoomMicMenuItem(pid: pid_t) -> AXUIElement? {
        let appEl = AXUIElementCreateApplication(pid)
        var barRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(appEl, kAXMenuBarAttribute as CFString,
                                            &barRef) == .success,
              let barRef, CFGetTypeID(barRef) == AXUIElementGetTypeID() else { return nil }
        var queue: [(AXUIElement, Int)] = [(barRef as! AXUIElement, 0)]
        var visited = 0
        while !queue.isEmpty, visited < 800 {
            let (el, depth) = queue.removeFirst()
            visited += 1
            if string(el, kAXMenuItemCmdCharAttribute as String) == "A",
               mutedFromMicLabel(label(of: el)) != nil {
                return el
            }
            if depth < 4 {
                for child in children(el) { queue.append((child, depth + 1)) }
            }
        }
        return nil
    }

    private static func label(of el: AXUIElement) -> String {
        [string(el, kAXDescriptionAttribute), string(el, kAXTitleAttribute)]
            .compactMap { $0 }.joined(separator: " ")
    }

    private static func string(_ el: AXUIElement, _ attribute: String) -> String? {
        var v: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, attribute as CFString, &v) == .success
        else { return nil }
        return v as? String
    }

    private static func children(_ el: AXUIElement) -> [AXUIElement] {
        var v: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, kAXChildrenAttribute as CFString,
                                            &v) == .success else { return [] }
        return (v as? [AXUIElement]) ?? []
    }

    // True while any process is capturing any camera (CoreMediaIO). During a
    // call this is effectively "my camera is on" — it needs no Accessibility
    // permission and no per-app UI scraping.
    static func cameraRunning() -> Bool {
        var devicesAddr = CMIOObjectPropertyAddress(
            mSelector: CMIOObjectPropertySelector(kCMIOHardwarePropertyDevices),
            mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeGlobal),
            mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementMain))
        var dataSize: UInt32 = 0
        guard CMIOObjectGetPropertyDataSize(CMIOObjectID(kCMIOObjectSystemObject),
                                            &devicesAddr, 0, nil, &dataSize) == noErr,
              dataSize > 0 else { return false }
        var devices = [CMIOObjectID](
            repeating: 0, count: Int(dataSize) / MemoryLayout<CMIOObjectID>.size)
        var used: UInt32 = 0
        guard CMIOObjectGetPropertyData(CMIOObjectID(kCMIOObjectSystemObject),
                                        &devicesAddr, 0, nil, dataSize, &used,
                                        &devices) == noErr else { return false }

        var runningAddr = CMIOObjectPropertyAddress(
            mSelector: CMIOObjectPropertySelector(kCMIODevicePropertyDeviceIsRunningSomewhere),
            mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeGlobal),
            mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementMain))
        for device in devices {
            var running: UInt32 = 0
            var size = UInt32(MemoryLayout<UInt32>.size)
            if CMIOObjectGetPropertyData(device, &runningAddr, 0, nil,
                                         size, &size, &running) == noErr, running != 0 {
                return true
            }
        }
        return false
    }

    // MARK: - Internals

    private func meetIn(_ app: NSRunningApplication) -> Detected? {
        guard axTrusted,
              let id = app.bundleIdentifier,
              Self.browserBundles.contains(id) else { return nil }

        let axApp = AXUIElementCreateApplication(app.processIdentifier)
        var windowRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(axApp, kAXFocusedWindowAttribute as CFString,
                                            &windowRef) == .success,
              let window = windowRef, CFGetTypeID(window) == AXUIElementGetTypeID()
        else { return nil }

        var titleRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(window as! AXUIElement,
                                            kAXTitleAttribute as CFString,
                                            &titleRef) == .success,
              let title = titleRef as? String else { return nil }

        let isMeet = title.contains("Google Meet")
            || title.hasPrefix("Meet – ") || title.hasPrefix("Meet - ")
            || title.hasPrefix("Meet —")
        return isMeet ? Detected(app: .meet, pid: app.processIdentifier) : nil
    }

    private func post(_ shortcut: CallShortcut, to pid: pid_t) {
        guard let source = CGEventSource(stateID: .hidSystemState),
              let down = CGEvent(keyboardEventSource: source, virtualKey: shortcut.keyCode,
                                 keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: shortcut.keyCode,
                               keyDown: false) else { return }
        down.flags = shortcut.flags
        up.flags = shortcut.flags
        down.postToPid(pid)
        up.postToPid(pid)
    }
}
