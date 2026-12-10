// Wake Up Jeff menu-bar indicator. Build: swiftc -O -swift-version 5 WakeUpJeffIndicator.swift
//
// Environment (empty counts as unset):
//   WAKEUPJEFF_STATE            state file path
//   WAKEUPJEFF_PMSET            pmset path (also inherited by the control script)
//   WAKEUPJEFF_LOG              event log path
//   WAKEUPJEFF_CTL              control script path
//   WAKEUPJEFF_NO_TIMER_GRACE   seconds before an unserved arm is reverted (default 120)
//   WAKEUPJEFF_DEADLINE_GRACE   seconds past a deadline before the indicator reverts (default 60)
//   WAKEUPJEFF_ADMIN_TEST       drops the admin-privileges clause (tests)
//   WAKEUPJEFF_TEST_DIR         enables the test hooks and writes title/menu/rect/button.png/notify there
import AppKit
import Foundation

func env(_ key: String) -> String? {
    guard let v = ProcessInfo.processInfo.environment[key], !v.isEmpty else { return nil }
    return v
}

let home = NSHomeDirectory()
let statePath = env("WAKEUPJEFF_STATE") ?? "\(home)/Library/Application Support/wakeupjeff/state"
let pmsetPath = env("WAKEUPJEFF_PMSET") ?? "/usr/bin/pmset"
let logPath = env("WAKEUPJEFF_LOG") ?? "\(home)/Library/Logs/wakeupjeff.log"
let ctlPath: String? = env("WAKEUPJEFF_CTL")
let noTimerGrace = env("WAKEUPJEFF_NO_TIMER_GRACE").flatMap { Double($0) } ?? 120
let deadlineGrace = env("WAKEUPJEFF_DEADLINE_GRACE").flatMap { Double($0) } ?? 60
let testDir: String? = env("WAKEUPJEFF_TEST_DIR")

// MARK: process helper

struct RunResult {
    let status: Int32
    let out: String
    let err: String
}

func run(_ exe: String, _ args: [String], extraEnv: [String: String] = [:]) -> RunResult {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: exe)
    p.arguments = args
    var e = ProcessInfo.processInfo.environment
    for (k, v) in extraEnv { e[k] = v }
    p.environment = e
    let outPipe = Pipe()
    let errPipe = Pipe()
    p.standardOutput = outPipe
    p.standardError = errPipe
    do { try p.run() } catch { return RunResult(status: 127, out: "", err: "\(error)") }
    var outData = Data()
    var errData = Data()
    let group = DispatchGroup()
    group.enter()
    DispatchQueue.global().async {
        outData = outPipe.fileHandleForReading.readDataToEndOfFile()
        group.leave()
    }
    group.enter()
    DispatchQueue.global().async {
        errData = errPipe.fileHandleForReading.readDataToEndOfFile()
        group.leave()
    }
    p.waitUntilExit()
    group.wait()
    return RunResult(status: p.terminationStatus,
                     out: String(decoding: outData, as: UTF8.self),
                     err: String(decoding: errData, as: UTF8.self))
}

func ctl(_ action: String, _ args: [String] = [], extraEnv: [String: String] = [:]) -> RunResult {
    guard let path = ctlPath else { return RunResult(status: 127, out: "", err: "control script path not set") }
    return run("/bin/bash", [path, action, logPath, statePath] + args, extraEnv: extraEnv)
}

// MARK: readings

enum StateMode { case timed, indefinite }

struct StateInfo {
    let mode: StateMode
    let deadline: Int
    let armed: Int
}

// Same validity rule as the control script: one line, three fields, known mode, whole numbers.
func parseState(_ text: String) -> StateInfo? {
    var body = text
    if body.hasSuffix("\n") { body.removeLast() }
    if body.contains("\n") { return nil }
    let f = body.split(separator: " ", omittingEmptySubsequences: true).map(String.init)
    guard f.count == 3, let d = Int(f[1]), let a = Int(f[2]), d >= 0, a >= 0,
          f[1].allSatisfy({ $0.isNumber }), f[2].allSatisfy({ $0.isNumber }) else { return nil }
    switch f[0] {
    case "timed": return d == 0 ? nil : StateInfo(mode: .timed, deadline: d, armed: a)
    case "indefinite": return StateInfo(mode: .indefinite, deadline: d, armed: a)
    default: return nil
    }
}

// Same rule as the control script: a state file or the marker means we turned lid-close sleep off.
func setByUs() -> Bool {
    FileManager.default.fileExists(atPath: statePath) || FileManager.default.fileExists(atPath: statePath + ".ours")
}

struct Reading {
    var sleepDisabled: Int?
    var state: StateInfo?
    var ours: Bool
    var onAC: Bool
    var charge: Int?
}

func readReading() -> Reading {
    let pm = run(pmsetPath, ["-g"])
    var sd: Int?
    for line in pm.out.split(separator: "\n") where line.contains("SleepDisabled") {
        if let last = line.split(whereSeparator: { $0 == " " || $0 == "\t" }).last, let v = Int(last), v == 0 || v == 1 {
            sd = v
        }
        break
    }
    var state: StateInfo?
    if let text = try? String(contentsOfFile: statePath, encoding: .utf8) { state = parseState(text) }
    let batt = run(pmsetPath, ["-g", "batt"]).out
    let onAC = batt.contains("'AC Power'")
    var charge: Int?
    if let r = batt.range(of: "[0-9]+%", options: .regularExpression) {
        charge = Int(batt[r].dropLast())
    }
    return Reading(sleepDisabled: sd, state: state, ours: setByUs(), onAC: onAC, charge: charge)
}

func readFloor() -> Int? {
    guard let path = ctlPath, let text = try? String(contentsOfFile: path, encoding: .utf8) else { return nil }
    for line in text.split(separator: "\n") where line.hasPrefix("LOW_BATTERY_PCT=") {
        let digits = line.dropFirst("LOW_BATTERY_PCT=".count).prefix(while: { $0.isNumber })
        return Int(digits)
    }
    return nil
}

// MARK: formatting

let posix = Locale(identifier: "en_US_POSIX")

func clock(_ epoch: Int) -> String {
    let date = Date(timeIntervalSince1970: TimeInterval(epoch))
    let far = abs(date.timeIntervalSinceNow) >= 6 * 86400
    let f = DateFormatter()
    f.locale = posix
    f.dateFormat = Calendar.current.isDateInToday(date) ? "HH:mm" : far ? "HH:mm EEE d MMM" : "HH:mm EEE"
    return f.string(from: date)
}

func countdown(_ secs: Int) -> String {
    let s = max(0, secs)
    if s >= 600 * 60 { return String(format: "%dh%02dm", s / 3600, (s % 3600) / 60) }
    return String(format: "%d:%02d:%02d", s / 3600, (s % 3600) / 60, s % 60)
}

func errorText(_ r: RunResult) -> String {
    if r.err.contains("-128") { return "cancelled" }
    var line = r.err.split(separator: "\n").first.map(String.init) ?? ""
    if let rx = try? NSRegularExpression(pattern: "^[0-9]+:[0-9]+: execution error: (.*) \\(-?[0-9]+\\)$"),
       let m = rx.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)),
       let range = Range(m.range(at: 1), in: line) {
        line = String(line[range])
    }
    if line.hasPrefix("wakeupjeff: ") { line.removeFirst("wakeupjeff: ".count) }
    return line.isEmpty ? "exit \(r.status)" : line
}

// MARK: menu model

enum MenuAction {
    case start(minutes: Int?)
    case stop
    case quit
}

struct Row {
    var title: String
    var indent = 0
    var enabled = false
    var separator = false
    var action: MenuAction?
}

final class ActionBox: NSObject {
    let action: MenuAction
    init(_ a: MenuAction) { action = a }
}

// MARK: app

final class App: NSObject, NSApplicationDelegate, NSMenuDelegate {
    let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    let menu = NSMenu()
    let pollQueue = DispatchQueue(label: "wakeupjeff.poll")
    var menuOpen = false

    var reading: Reading?
    var ruleOK: Bool?
    var watcherOK: Bool?
    var busy: String?
    var problem: String?
    var polling = false
    var pollAgain = false
    var wantProbe = true
    var unservedSince: Date?
    var unservedNotified = false
    var revertFailed = false
    var lastProbe = Date.distantPast
    var floor: Int?
    var signalSource: DispatchSourceSignal?
    var stateSource: DispatchSourceFileSystemObject?

    var ctlReadable: Bool {
        guard let p = ctlPath else { return false }
        return FileManager.default.isReadableFile(atPath: p)
    }

    func applicationDidFinishLaunching(_ note: Notification) {
        NSApp.setActivationPolicy(.accessory)
        menu.autoenablesItems = false
        menu.delegate = self
        item.menu = menu
        item.button?.font = NSFont.monospacedDigitSystemFont(ofSize: NSFont.menuBarFont(ofSize: 0).pointSize, weight: .regular)
        item.button?.imagePosition = .imageLeft
        floor = readFloor()

        let pollTimer = Timer(timeInterval: 5, repeats: true) { [weak self] _ in self?.poll() }
        let drawTimer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in self?.redraw() }
        RunLoop.main.add(pollTimer, forMode: .common)
        RunLoop.main.add(drawTimer, forMode: .common)

        // Runs on the main thread on purpose, so sleep is back before this app is closed.
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.willPowerOffNotification, object: nil, queue: nil) { _ in
            if setByUs() { _ = ctl("revert", ["logout"]) }
        }

        if testDir != nil { setupTestHooks() }
        redraw()
        poll()
        watchState()
    }

    // MARK: polling

    // Shows a start or stop from the command line at once. The poll timer is the fallback.
    func watchState() {
        let dir = (statePath as NSString).deletingLastPathComponent
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let fd = open(dir, O_EVTONLY)
        if fd < 0 { return }
        let src = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: .write, queue: .main)
        src.setEventHandler { [weak self] in
            // Removing the lock is the command's last step, so nothing is half done by then.
            if !FileManager.default.fileExists(atPath: statePath + ".lock") { self?.poll() }
        }
        src.setCancelHandler { close(fd) }
        src.resume()
        stateSource = src
    }

    func poll(forceProbe: Bool = false) {
        if forceProbe { wantProbe = true }
        if polling { pollAgain = true; return }
        polling = true
        let probe = wantProbe || Date().timeIntervalSince(lastProbe) >= 60
        wantProbe = false
        pollQueue.async { [weak self] in
            let r = readReading()
            var rule: Bool?
            var watcher: Bool?
            if probe && ctlPath != nil {
                rule = ctl("check-rule").status == 0
                watcher = ctl("check-watcher").status == 0
            }
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.polling = false
                if r.sleepDisabled != self.reading?.sleepDisabled { self.problem = nil }
                self.reading = r
                if probe {
                    self.ruleOK = rule
                    self.watcherOK = watcher
                    self.lastProbe = Date()
                }
                self.safetyNet()
                self.redraw()
                if self.pollAgain { self.pollAgain = false; self.poll() }
            }
        }
    }

    // MARK: derived state

    var armed: Bool { reading?.sleepDisabled == 1 }

    var unserved: Bool {
        guard let r = reading, r.sleepDisabled == 1 else { return false }
        return r.state == nil || watcherOK == false
    }

    // Another app or a manual pmset turned lid-close sleep off, so it is not ours to undo.
    var foreign: Bool { reading.map { $0.sleepDisabled == 1 && !$0.ours } ?? false }

    var presetsEnabled: Bool { ruleOK == true && watcherOK == true && busy == nil && ctlReadable }

    func now() -> Int { Int(Date().timeIntervalSince1970) }

    // MARK: safety net

    func safetyNet() {
        guard let r = reading, r.sleepDisabled == 1, r.ours, busy == nil else {
            unservedSince = nil
            unservedNotified = false
            revertFailed = false
            return
        }
        if revertFailed || !ctlReadable { return }
        if !r.onAC, let c = r.charge, let f = floor, c <= f {
            autoRevert("low_battery charge=\(c)%")
            return
        }
        if unserved {
            if unservedSince == nil { unservedSince = Date() }
            if !unservedNotified {
                unservedNotified = true
                notify(noTimerLine)
            }
            if let since = unservedSince, Date().timeIntervalSince(since) >= noTimerGrace {
                autoRevert("indicator_no_timer")
            }
            return
        }
        unservedSince = nil
        unservedNotified = false
        if let s = r.state, s.mode == .timed, Double(now() - s.deadline) > deadlineGrace {
            autoRevert("indicator_deadline")
        }
    }

    func autoRevert(_ reason: String) {
        busy = "restoring…"
        redraw()
        DispatchQueue.global().async { [weak self] in
            let res = ctl("revert", [reason])
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.busy = nil
                if res.status != 0 {
                    self.revertFailed = true
                    self.notify(self.revertFailedLine)
                }
                self.poll(forceProbe: true)
            }
        }
    }

    // MARK: actions

    func perform(_ action: MenuAction) {
        switch action {
        case .quit:
            guard busy == nil else { return }
            if !setByUs() { exit(0) }
            restoreSleep(failure: "Couldn't quit", thenQuit: true)
        case .start(let minutes):
            guard busy == nil, presetsEnabled else { return }
            busy = "starting…"
            problem = nil
            unservedSince = nil
            unservedNotified = false
            revertFailed = false
            redraw()
            DispatchQueue.global().async { [weak self] in
                let menuEnv = ["WAKEUPJEFF_SOURCE": "menu"]
                let res: RunResult
                if let m = minutes { res = ctl("arm", [String(m * 60), String(m)], extraEnv: menuEnv) } else { res = ctl("on", extraEnv: menuEnv) }
                DispatchQueue.main.async {
                    guard let self = self else { return }
                    self.busy = nil
                    if res.status != 0 { self.report("Couldn't start: \(errorText(res))") }
                    self.poll(forceProbe: true)
                    self.redraw()
                    if res.status == 0 { self.verifyStart() }
                }
            }
        case .stop:
            restoreSleep(failure: "Couldn't stop")
        }
    }

    func restoreSleep(failure: String, thenQuit: Bool = false) {
        guard busy == nil else { return }
        busy = "stopping…"
        problem = nil
        redraw()
        DispatchQueue.global().async { [weak self] in
            var res = ctl("off")
            if res.status == 4 {
                var e = ["WAKEUPJEFF_SUDO": "admin"]
                if let t = env("WAKEUPJEFF_ADMIN_TEST") { e["WAKEUPJEFF_ADMIN_TEST"] = t }
                res = ctl("off", extraEnv: e)
            }
            var bad = res.status == 0 ? nil : errorText(res)
            if bad == nil && readReading().sleepDisabled != 0 { bad = "normal sleep isn't back" }
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.busy = nil
                if let bad = bad {
                    self.report("\(failure): \(bad)")
                } else if thenQuit {
                    exit(0)
                }
                self.poll(forceProbe: true)
                self.redraw()
            }
        }
    }

    // A timer with sleep back on means something undid the start. No timer means it was stopped.
    func verifyStart() {
        DispatchQueue.global().asyncAfter(deadline: .now() + 3) { [weak self] in
            let r = readReading()
            DispatchQueue.main.async {
                guard let self = self, self.busy == nil, r.state != nil, r.sleepDisabled == 0 else { return }
                self.reading = r
                self.report("Couldn't start. Try again.")
                self.redraw()
            }
        }
    }

    // Clicking closes the menu, so say it where it can be seen.
    func report(_ text: String) {
        problem = text
        notify(text)
    }

    @objc func menuClicked(_ sender: NSMenuItem) {
        if let box = sender.representedObject as? ActionBox { perform(box.action) }
    }

    // MARK: notifications

    func notify(_ text: String) {
        if let dir = testDir {
            let path = dir + "/notify"
            let line = text.replacingOccurrences(of: "\n", with: " ") + "\n"
            if let h = FileHandle(forWritingAtPath: path) {
                h.seekToEndOfFile()
                h.write(Data(line.utf8))
                try? h.close()
            } else {
                try? line.write(toFile: path, atomically: false, encoding: .utf8)
            }
            return
        }
        DispatchQueue.global().async {
            _ = run("/usr/bin/osascript", [
                "-e", "on run argv",
                "-e", "display notification (item 1 of argv) with title \"Wake Up Jeff\"",
                "-e", "end run",
                text,
            ])
        }
    }

    // MARK: display

    struct Look {
        var symbol: String
        var glyph: String
        var title: String
        var tip: String
    }

    // Without the rule the timer can't turn sleep back on, so nothing here may promise it.
    var noTimerLine: String {
        if ruleOK != true { return "Jeff is awake with no timer. Choose Stop to end it." }
        let wait = noTimerGrace >= 60 ? "\(Int(noTimerGrace / 60)) min" : "\(Int(noTimerGrace)) s"
        return "Jeff is awake with no timer. Normal sleep returns within \(wait)."
    }

    let revertFailedLine = "Normal sleep didn't come back by itself. Choose Stop."

    // First row of the menu, and the tooltip.
    func statusLine() -> String {
        guard let r = reading else { return "Checking…" }
        guard let sd = r.sleepDisabled else { return "Can't read this Mac's sleep setting" }
        if sd == 0 { return "Normal sleep, so Jeff can nap" }
        if foreign { return "Something else is keeping Jeff awake, even with the lid closed" }
        if revertFailed { return revertFailedLine }
        if unserved { return noTimerLine }
        if let s = r.state, s.mode == .timed, ruleOK == true {
            return "Jeff is awake until \(clock(s.deadline)), even with the lid closed"
        }
        return "Jeff is awake until you choose Stop, even with the lid closed"
    }

    func look() -> Look {
        let symbol: String
        let glyph: String
        var title: String
        switch (reading?.sleepDisabled, reading?.state) {
        case (nil, _):
            (symbol, glyph, title) = ("questionmark.circle", "?", "?")
        case (1?, let state):
            if !unserved, let s = state {
                (symbol, glyph) = ("cup.and.saucer.fill", "☕")
                title = s.mode == .timed ? countdown(s.deadline - now()) : "∞"
            } else {
                (symbol, glyph, title) = ("exclamationmark.triangle.fill", "⚠", "AWAKE, no timer")
            }
        default:
            (symbol, glyph, title) = ("moon.zzz", "☾", "")
        }
        if let b = busy { title = b }
        return Look(symbol: symbol, glyph: glyph, title: title, tip: "Wake Up Jeff: \(statusLine())")
    }

    func rows() -> [Row] {
        var out: [Row] = []
        out.append(Row(title: statusLine()))
        if !ctlReadable || ruleOK == false || watcherOK == false {
            out.append(Row(title: "Setup isn't finished. In Terminal, run: wakeupjeff setup"))
        }
        if let p = problem { out.append(Row(title: p)) }
        if armed { out.append(Row(title: "Stop", enabled: busy == nil && ctlReadable, action: .stop)) }
        out.append(Row(title: "", separator: true))
        out.append(Row(title: armed ? "Change to" : "Keep awake with the lid closed"))
        let on = presetsEnabled
        out.append(Row(title: "30 minutes", indent: 1, enabled: on, action: .start(minutes: 30)))
        out.append(Row(title: "1 hour", indent: 1, enabled: on, action: .start(minutes: 60)))
        out.append(Row(title: "2 hours", indent: 1, enabled: on, action: .start(minutes: 120)))
        out.append(Row(title: "4 hours", indent: 1, enabled: on, action: .start(minutes: 240)))
        out.append(Row(title: "Indefinitely", indent: 1, enabled: on, action: .start(minutes: nil)))
        out.append(Row(title: "", separator: true))
        let quitTitle = armed && !foreign ? "Stop and quit Wake Up Jeff" : "Quit Wake Up Jeff"
        out.append(Row(title: quitTitle, enabled: busy == nil, action: .quit))
        return out
    }

    func redraw() {
        let l = look()
        if let button = item.button {
            let image = NSImage(systemSymbolName: l.symbol, accessibilityDescription: l.tip)
            image?.isTemplate = true
            button.image = image
            if image != nil {
                button.title = l.title.isEmpty ? "" : " " + l.title
            } else {
                button.title = l.title.isEmpty ? l.glyph : l.glyph + " " + l.title
            }
            button.toolTip = l.tip
            button.setAccessibilityLabel(l.tip)
        }
        let r = rows()
        applyMenu(r)
        if testDir != nil { writeTestFiles(look: l, rows: r, hasImage: item.button?.image != nil) }
    }

    func applyMenu(_ r: [Row]) {
        // Same shape: update in place, so the menu can change while it's open.
        let sameShape = menu.items.count == r.count && zip(menu.items, r).allSatisfy {
            $0.isSeparatorItem == $1.separator && ($0.action == nil) == ($1.action == nil) && $0.indentationLevel == $1.indent
        }
        if sameShape {
            for (i, row) in r.enumerated() where !row.separator {
                let mi = menu.items[i]
                mi.title = row.title
                mi.isEnabled = row.enabled
                mi.representedObject = row.action.map { ActionBox($0) }
            }
            return
        }
        if menuOpen { return }
        menu.removeAllItems()
        for row in r {
            if row.separator { menu.addItem(.separator()); continue }
            let mi = NSMenuItem(title: row.title, action: row.action == nil ? nil : #selector(menuClicked(_:)), keyEquivalent: "")
            mi.target = self
            mi.isEnabled = row.enabled
            mi.indentationLevel = row.indent
            mi.representedObject = row.action.map { ActionBox($0) }
            menu.addItem(mi)
        }
    }

    func menuNeedsUpdate(_ menu: NSMenu) { redraw() }

    func menuWillOpen(_ menu: NSMenu) {
        menuOpen = true
        poll(forceProbe: true)
    }

    // No redraw: it could swap out the clicked item before its action runs.
    func menuDidClose(_ menu: NSMenu) {
        menuOpen = false
        problem = nil
    }

    // MARK: test hooks

    func writeTestFiles(look: Look, rows: [Row], hasImage: Bool) {
        guard let dir = testDir, let button = item.button, let window = button.window else { return }
        let title = hasImage ? (look.title.isEmpty ? "" : look.title) : look.title
        let titleLine = (hasImage ? "image [\(title)]" : "[\(look.glyph)\(title.isEmpty ? "" : " " + title)]") + "\n"
        try? titleLine.write(toFile: dir + "/title", atomically: true, encoding: .utf8)
        var lines: [String] = []
        for r in rows {
            if r.separator { lines.append("-----"); continue }
            lines.append((r.enabled ? "[on]  " : "[off] ") + String(repeating: "  ", count: r.indent) + r.title)
        }
        lines.append("menu_open=\(menuOpen)")
        try? (lines.joined(separator: "\n") + "\n").write(toFile: dir + "/menu", atomically: true, encoding: .utf8)

        let screenRect = window.convertToScreen(button.convert(button.bounds, to: nil))
        let top = NSScreen.screens.first?.frame.height ?? 0
        let rect = String(format: "%.0f,%.0f,%.0f,%.0f\n", screenRect.minX, top - screenRect.maxY, screenRect.width, screenRect.height)
        try? rect.write(toFile: dir + "/rect", atomically: true, encoding: .utf8)

        if let rep = button.bitmapImageRepForCachingDisplay(in: button.bounds) {
            button.cacheDisplay(in: button.bounds, to: rep)
            let out = NSImage(size: button.bounds.size)
            out.lockFocus()
            NSColor(white: 0.45, alpha: 1).setFill()
            NSRect(origin: .zero, size: button.bounds.size).fill()
            rep.draw(in: NSRect(origin: .zero, size: button.bounds.size))
            out.unlockFocus()
            if let tiff = out.tiffRepresentation, let bmp = NSBitmapImageRep(data: tiff),
               let png = bmp.representation(using: .png, properties: [:]) {
                try? png.write(to: URL(fileURLWithPath: dir + "/button.png"))
            }
        }
    }

    func setupTestHooks() {
        guard let dir = testDir else { return }
        signal(SIGUSR1, SIG_IGN)
        let src = DispatchSource.makeSignalSource(signal: SIGUSR1, queue: .main)
        src.setEventHandler { [weak self] in
            guard let self = self,
                  let text = try? String(contentsOfFile: dir + "/cmd", encoding: .utf8) else { return }
            let parts = text.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: " ").map(String.init)
            switch parts.first {
            case "stop": self.perform(.stop)
            case "quit": self.perform(.quit)
            case "click":
                if let i = self.menu.items.firstIndex(where: { $0.title == parts.dropFirst().joined(separator: " ") }) { self.menu.performActionForItem(at: i) }
            case "open":
                self.menuNeedsUpdate(self.menu)
                self.menuWillOpen(self.menu)
            case "close": self.menuDidClose(self.menu)
            case "logout":
                NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.willPowerOffNotification, object: NSWorkspace.shared)
            case "start":
                if parts.count > 1, parts[1] == "on" { self.perform(.start(minutes: nil)) } else if parts.count > 1, let m = Int(parts[1]) { self.perform(.start(minutes: m)) }
            default: break
            }
        }
        src.resume()
        signalSource = src
    }
}

// MARK: single instance

func takeInstanceLock() -> Bool {
    let tmp = env("TMPDIR") ?? NSTemporaryDirectory()
    let sanitized = String(statePath.map { $0.isLetter || $0.isNumber ? $0 : "_" })
    let path = (tmp as NSString).appendingPathComponent("wakeupjeff-indicator-\(sanitized).lock")
    let fd = open(path, O_CREAT | O_RDWR, 0o600)
    if fd < 0 { return true }
    return flock(fd, LOCK_EX | LOCK_NB) == 0
}

if !takeInstanceLock() { exit(0) }

let app = NSApplication.shared
let delegate = App()
app.delegate = delegate
app.run()
