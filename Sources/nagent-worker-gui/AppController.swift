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

/// The page shown in the panel.
@MainActor
final class PanelPage: ObservableObject {
    @Published var settings = false
    /// While a window for choosing a file is open, a click outside the panel
    /// does not close it.
    @Published var choosing = false
}

/// The status item and its panel. AppKit, because a MenuBarExtra's window
/// cannot be resized by the user; the shape is task-clock-gui's.
@MainActor
final class AppController: NSObject, NSApplicationDelegate {
    private let monitor: Monitor
    private let page = PanelPage()
    private var statusItem: NSStatusItem?
    private var panel: StatusPanel?
    /// Kept here: AppKit's own answer lags behind.
    private var isOpen = false
    private var openedAt = Date.distantPast
    private var clicks: [Any] = []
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
        }) { [weak self] in
            self?.open()
            // Tall enough for all of it.
            self?.panel?.setFrame(NSRect(x: 100, y: 40, width: 420, height: 1300), display: true)
            return self?.panel
        }
        #endif
        changes = monitor.$assessment.removeDuplicates().sink { [weak self] in self?.draw($0) }
        #if DEBUG
        monitor.onRead = { [weak self] in self?.aid?.recordRead() }
        #endif
        monitor.start()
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

    @objc private func toggle() { isOpen ? close() : open() }

    private func open() {
        let panel = panel ?? makePanel()
        self.panel = panel
        page.settings = false
        // Made on opening and dropped on closing: nothing is drawn while hidden.
        let host = NSHostingView(rootView: PanelView(monitor: monitor, page: page))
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
    }

    private func closeByClick() {
        if !page.choosing { close() }
    }

    /// The app may never have been active, and then loses no focus: clicks
    /// elsewhere are watched while the panel is open.
    private func watchClicks() {
        let events: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown]
        let elsewhere = NSEvent.addGlobalMonitorForEvents(matching: events) { [weak self] _ in
            MainActor.assumeIsolated { self?.closeByClick() }
        }
        let own = NSEvent.addLocalMonitorForEvents(matching: events) { [weak self] event in
            let window = event.window
            MainActor.assumeIsolated {
                // The status item's own click toggles.
                guard let self, window !== self.panel, window !== self.statusItem?.button?.window else { return }
                self.closeByClick()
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
            if page.settings { page.settings = false } else { close() }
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
