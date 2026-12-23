import AppKit
import Combine
import NagentClient
import NagentWorkerCore
import SwiftUI

/// Takes the keyboard without the app being active. Esc goes to the panel's
/// content first: one page back, and closing from the list.
final class StatusPanel: NSPanel {
    var onCancel: (() -> Void)?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    override func cancelOperation(_ sender: Any?) { onCancel?() }
}

/// Tells a click elsewhere from one on the status item, whose own action
/// toggles the panel. macOS can report a press on the item as a click in
/// another app, before the action: closing for it would make the action open
/// the panel again.
struct ClickAway {
    /// A click takes less, and no one means two within it.
    static let sameClick = 0.4
    private var closedAt: Double?

    mutating func closes(at now: Double, pointer: NSPoint, item: NSRect?, rightClick: Bool = false) -> Bool {
        // The item acts on left clicks only: no one else closes for a right one.
        // The frame's upper edge is the screen's, which the pointer can reach.
        if !rightClick, let item, NSPointInRect(pointer, item.insetBy(dx: -1, dy: -1)) { return false }
        closedAt = now
        return true
    }

    /// For the item in another display's menu bar, whose place is not known.
    func isSameClick(at now: Double) -> Bool { closedAt.map { now - $0 < Self.sameClick } ?? false }
}

/// The status item and its panel. AppKit, because a MenuBarExtra's window
/// cannot be resized by the user; the shape is task-clock-gui's.
@MainActor
final class AppController: NSObject, NSApplicationDelegate {
    private let monitor: Monitor
    private let center: ActionCenter
    private var notices: Notices?
    private var quitDialogOpen = false
    private var statusItem: NSStatusItem?
    private var panel: StatusPanel?
    /// Kept here: AppKit's own answer lags behind.
    private var isOpen = false
    private var openedAt = Date.distantPast
    private var clicks: [Any] = []
    private var clickAway = ClickAway()
    private var changes: AnyCancellable?
    #if DEBUG
    private var aid: DebugAid?
    #endif

    override init() {
        let own = ProcessInfo.processInfo.environment
        var override: [String: String] = [:]
        #if DEBUG
        override["HOME"] = own["NAGENT_WORKER_GUI_HOME"]
        override["NAGENT_STATE_DIR"] = own["NAGENT_WORKER_GUI_STATE_DIR"]
        #endif
        let environment = nagentEnvironment(from: own, home: NSHomeDirectory(), override: override)
        let wording = Wording(Language(preferred: Locale.preferredLanguages), calendar: .autoupdatingCurrent)
        monitor = Monitor(client: NagentClient(environment: environment), defaults: .standard, wording: wording)
        center = ActionCenter(monitor: monitor)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.imagePosition = .imageLeading
        item.button?.target = self
        item.button?.action = #selector(toggle)
        statusItem = item
        #if DEBUG
        aid = DebugAid(acknowledge: { [weak self] in
            guard let monitor = self?.monitor else { return }
            monitor.acknowledge(monitor.assessment.problems.compactMap(\.past))
        }, press: { [weak self] name in
            guard let center = self?.center else { return }
            let words = name.split(separator: " ").map(String.init)
            switch words.first {
            case "entry": center.open(words.last)
            case "worker": center.show(.worker)
            case "settings": center.show(.settings)
            case "earlier": if let day = self?.monitor.dayBeside(-1) { self?.monitor.show(day: day) }
            case "today": self?.monitor.showToday()
            case "back": _ = center.back()
            case "confirm": center.confirm()
            // From the run loop, as a button does it: a dialog opened inside a
            // block of the main queue would hold back all the others.
            case "quit": RunLoop.main.perform { MainActor.assumeIsolated { NSApp.terminate(nil) } }
            case let action?: Action(rawValue: action).map(center.choose)
            case nil: break
            }
        }) { [weak self] in
            guard let self else { return nil }
            if !isOpen { open() }
            // Tall enough for all of it.
            panel?.setFrame(NSRect(x: 100, y: 40, width: 420, height: 1300), display: true)
            return panel
        }
        #endif
        changes = monitor.$assessment.removeDuplicates().sink { [weak self] in self?.draw($0) }
        let notices = Notices(wording: monitor.wording) { [weak self] in
            if let self, !self.isOpen { self.open() }
        }
        self.notices = notices
        notices.start { [weak self] in
            self?.monitor.notify = { [weak self] notice in
                self?.notices?.show(notice)
                #if DEBUG
                self?.aid?.note("notice \(notice.kind.rawValue) \(notice.count)")
                #endif
            }
        }
        #if DEBUG
        center.onAnswer = { [weak self] in self?.aid?.note("answer \($0.action.rawValue) \($0.answer)") }
        monitor.onRead = { [weak self] in self?.aid?.recordRead() }
        #endif
        monitor.start()
    }

    /// An operation under way is waited for, for as long as it can take; the
    /// operator may choose not to.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard center.sending != nil else { return .terminateNow }
        let w = monitor.wording
        let alert = NSAlert()
        alert.messageText = w.waitingForAnswer
        alert.informativeText = w.text("答えが来たら終了する。待たずに終えると、通ったかどうかは分からない",
                                       "NagentWorker quits when it is here. If you do not wait, you will not know whether it went through")
        alert.addButton(withTitle: w.text("終了しない", "Don't quit"))
        alert.addButton(withTitle: w.text("待たずに終了", "Quit without waiting"))
        center.ended = { NSApp.abortModal() }
        quitDialogOpen = true
        defer {
            center.ended = nil
            quitDialogOpen = false
        }
        return alert.runModal() == .alertFirstButtonReturn ? .terminateCancel : .terminateNow
    }

    func applicationWillTerminate(_ notification: Notification) { monitor.stop() }

    func applicationDidResignActive(_ notification: Notification) {
        // Focus can bounce right after opening.
        if Date().timeIntervalSince(openedAt) > 0.5 { closeByClick() }
    }

    private func draw(_ a: Assessment) {
        guard let button = statusItem?.button else { return }
        let words = monitor.wording.accessibility(a)
        let image = NSImage(systemSymbolName: Symbols.menuBar(a.state), accessibilityDescription: words)
        image?.isTemplate = true
        button.image = image
        button.title = badge(a.waitingCount)
        button.toolTip = words
        button.setAccessibilityLabel(words)
        #if DEBUG
        aid?.record(a)
        #endif
    }

    // MARK: - Panel

    @objc private func toggle() {
        if isOpen {
            close()
        } else if !clickAway.isSameClick(at: ProcessInfo.processInfo.systemUptime) {
            open()
        }
    }

    private func open() {
        let panel = panel ?? makePanel()
        self.panel = panel
        // Made on opening and dropped on closing: nothing is drawn while hidden.
        let host = NSHostingView(rootView: PanelView(monitor: monitor, center: center))
        host.sizingOptions = []
        host.autoresizingMask = [.width, .height]
        panel.contentView = host
        place(panel)
        NSApp.activate()
        panel.makeKeyAndOrderFront(nil)
        panel.orderFrontRegardless()
        isOpen = true
        openedAt = Date()
        watchClicks()
        monitor.panelOpened()
        center.panelOpened()
    }

    /// Every way of closing comes through here.
    private func close() {
        guard isOpen else { return }
        isOpen = false
        clicks.forEach(NSEvent.removeMonitor)
        clicks = []
        panel?.orderOut(nil)
        panel?.contentView = nil
        monitor.panelClosed()
        center.panelClosed()
    }

    private func closeByClick(right: Bool = false) {
        guard isOpen, !center.choosing, !quitDialogOpen,
              clickAway.closes(at: ProcessInfo.processInfo.systemUptime, pointer: NSEvent.mouseLocation, item: statusItem?.button?.window?.frame, rightClick: right)
        else { return }
        close()
    }

    /// The app may never have been active, and then loses no focus: clicks
    /// elsewhere are watched while the panel is open.
    private func watchClicks() {
        let events: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown]
        let elsewhere = NSEvent.addGlobalMonitorForEvents(matching: events) { [weak self] event in
            let right = event.type == .rightMouseDown
            MainActor.assumeIsolated { self?.closeByClick(right: right) }
        }
        let own = NSEvent.addLocalMonitorForEvents(matching: events) { [weak self] event in
            let window = event.window, right = event.type == .rightMouseDown
            MainActor.assumeIsolated {
                // The status item's own left click toggles.
                guard let self, window !== self.panel, right || window !== self.statusItem?.button?.window else { return }
                self.closeByClick(right: right)
            }
            return event
        }
        clicks = [elsewhere, own].compactMap { $0 }
    }

    private func makePanel() -> StatusPanel {
        // Without .nonactivatingPanel it can stay invisible until macOS lets
        // the app become active.
        let p = StatusPanel(contentRect: NSRect(x: 0, y: 0, width: 420, height: 560),
                            styleMask: [.titled, .closable, .resizable, .fullSizeContentView, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        p.titleVisibility = .hidden
        p.titlebarAppearsTransparent = true
        p.isFloatingPanel = true
        p.level = .floating
        p.isReleasedWhenClosed = false
        p.hidesOnDeactivate = false
        for button in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] { p.standardWindowButton(button)?.isHidden = true }
        p.contentMinSize = NSSize(width: 360, height: 320)
        p.setFrameAutosaveName("NagentWorkerPanel")
        p.onCancel = { [weak self] in
            guard let self else { return }
            if !center.back() { close() }
        }
        return p
    }

    /// Under the status item, within its screen.
    private func place(_ panel: NSPanel) {
        guard let button = statusItem?.button, let window = button.window else { return }
        let visible = (window.screen ?? NSScreen.main)?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let size = NSSize(width: min(panel.frame.width, visible.width - 16), height: min(panel.frame.height, visible.height - 16))
        let anchor = window.convertToScreen(button.convert(button.bounds, to: nil))
        let x = min(max(anchor.midX - size.width / 2, visible.minX + 8), visible.maxX - size.width - 8)
        let y = min(max(anchor.minY - size.height - 6, visible.minY + 8), visible.maxY - size.height - 8)
        panel.setFrame(NSRect(origin: NSPoint(x: x, y: y), size: size), display: false)
    }
}
