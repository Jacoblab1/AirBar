import SwiftUI
import AppKit
import Combine

@main @MainActor
final class App: NSObject, NSApplicationDelegate, NSWindowDelegate, NSPopoverDelegate {
    private var mapWindow: NSWindow?
    private var mapModel: StationMap?
    private let store = Store()
    private var status: NSStatusItem!
    private var observer: AnyCancellable?
    private var renderQueued = false
    private lazy var panel: NSPopover = {
        let panel = NSPopover()
        let host = NSHostingController(rootView:Panel(
            openMap:{ [weak self] in self?.showMap() },
            expandMap:{ [weak self] in self?.showMap(recenter:true) }, store:store))
        panel.delegate = self
        host.sizingOptions = [.preferredContentSize]
        panel.contentViewController = host
        panel.behavior = .transient
        return panel
    }()

    static func main() {
        let app = NSApplication.shared
        let delegate = App()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        withExtendedLifetime(delegate) { app.run() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        status = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        status.autosaveName = "AirBar"
        if let button = status.button {
            button.image = NSImage(systemSymbolName:"wind", accessibilityDescription:"Air quality")
            button.imagePosition = .imageLeading
            button.font = .monospacedDigitSystemFont(ofSize: 13, weight: .medium)
            button.target = self
            button.action = #selector(togglePanel)
        }
        observer = store.objectWillChange.sink { [weak self] in
            // Store publishes several fields together, before their values change.
            guard let self, !self.renderQueued else { return }
            self.renderQueued = true
            DispatchQueue.main.async { [weak self] in
                self?.renderQueued = false
                self?.render()
            }
        }
        render()
        store.start()
    }

    private func render() {
        guard let button = status.button else { return }
        let tooltip: String
        if let reading = store.current {
            let prefix = reading.estimated ? "≈" : ""
            let label = " \(prefix)\(reading.number)"
            if button.title != label + " ●" {
                let title = NSMutableAttributedString(string: label, attributes: [.font:button.font!])
                let dot = NSAttributedString(string:" ●", attributes:[
                    .font:NSFont.systemFont(ofSize:10, weight:.bold),
                    .foregroundColor:NSColor(palette[AQI.band(reading.value)])])
                title.append(dot)
                button.attributedTitle = title
            }
            tooltip = "\(store.place?.name ?? "AirBar") · US AQI\(label) · \(reading.category)\n\(reading.origin.title) · \(reading.time.formatted(date:.omitted,time:.shortened))"
        } else {
            let label = store.locating || store.refreshing ? " …" : " —"
            if button.title != label { button.title = label }
            tooltip = store.warning ?? "AirBar · Local air quality"
        }
        if button.toolTip != tooltip {
            button.toolTip = tooltip
            button.setAccessibilityLabel(tooltip)
        }
    }

    func popoverWillShow(_ notification: Notification) { store.panelVisible = true }
    func popoverDidClose(_ notification: Notification) { store.panelVisible = false }

    private func showMap(recenter: Bool = false) {
        panel.performClose(nil)
        NSApp.activate()
        if let mapWindow {
            if recenter { mapModel?.goToMenuLocation() }
            mapWindow.makeKeyAndOrderFront(nil)
            return
        }
        store.mapVisible = true
        let model = StationMap(store:store)
        let window = NSWindow(contentRect:NSRect(x:0,y:0,width:1050,height:740),
            styleMask:[.titled,.closable,.miniaturizable,.resizable], backing:.buffered, defer:false)
        window.title = "AirBar — Air quality map"
        window.isReleasedWhenClosed = false
        window.delegate = self
        let host = NSHostingController(rootView:MapScreen(model:model))
        host.sizingOptions = []
        window.contentViewController = host
        window.contentMinSize = NSSize(width:820,height:520)
        window.setContentSize(NSSize(width:1050,height:740))
        window.center()
        window.setFrameAutosaveName("AirBarStationMap")
        mapWindow = window
        mapModel = model
        window.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        mapModel?.stop()
        store.mapVisible = false
        mapModel = nil
        mapWindow = nil
    }

    @objc private func togglePanel() {
        guard let button = status.button else { return }
        if panel.isShown { panel.performClose(nil); return }
        NSApp.activate()
        panel.show(relativeTo: button.bounds, of: button, preferredEdge:.minY)
        panel.contentViewController?.view.window?.makeKey()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !panel.isShown { togglePanel() }
        return true
    }
}
