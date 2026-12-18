import SwiftUI
import AppKit

@main
@MainActor
final class VolioApp: NSObject, NSApplicationDelegate {
    private let controls = Controls()
    private var status: NSStatusItem!
    private let panel = NSPopover()
    private var host: NSHostingController<Panel>!
    private var ending = false

    static func main() {
        let app = NSApplication.shared
        let delegate = VolioApp()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        withExtendedLifetime(delegate) { app.run() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        status = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let btn = status.button {
            let symbol = NSImage(systemSymbolName:"slider.horizontal.3",accessibilityDescription:"Volio")
            symbol?.isTemplate = true
            btn.image = symbol
            if symbol == nil { btn.title = "Volio" }
            btn.target = self
            btn.action = #selector(toggle)
            btn.toolTip = "Volio · Volume par app"
        }
        panel.behavior = .transient
        panel.animates = false
        host = NSHostingController(rootView: Panel(model:controls))
        host.sizingOptions = [.preferredContentSize]
        panel.contentViewController = host
        let center = NSWorkspace.shared.notificationCenter
        center.addObserver(self,selector:#selector(willSleep),name:NSWorkspace.willSleepNotification,object:nil)
        center.addObserver(self,selector:#selector(didWake),name:NSWorkspace.didWakeNotification,object:nil)
        controls.adjusted = { [weak self] in
            guard let self else { return }
            let hasError = self.controls.view.problem != nil || self.controls.view.rows.contains { $0.error != nil }
            self.status.button?.toolTip = hasError ? "Volio · Vérifie les réglages audio" : "Volio · Volume par app"
        }
        controls.start()
        if !UserDefaults.standard.bool(forKey:"volio.welcomed") {
            DispatchQueue.main.asyncAfter(deadline:.now()+0.3) { [weak self] in
                guard let self, !self.panel.isShown else { return }
                self.show()
                if self.panel.isShown { UserDefaults.standard.set(true,forKey:"volio.welcomed") }
            }
        }
    }

    @objc private func willSleep() { controls.audio.sleep(true) }
    @objc private func didWake() { controls.audio.sleep(false) }

    @objc private func toggle() {
        if panel.isShown { panel.performClose(nil) } else { show() }
    }

    private func show() {
        guard let btn = status?.button, !ending else { return }
        controls.options = false
        controls.audio.refresh()
        NSApp.activate()
        host.view.layoutSubtreeIfNeeded()
        let size = host.view.fittingSize
        if size.height > 0 { panel.contentSize = NSSize(width:358,height:ceil(size.height)) }
        panel.show(relativeTo:btn.bounds,of:btn,preferredEdge:.minY)
        panel.contentViewController?.view.window?.makeKey()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !panel.isShown { show() }
        return true
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if !ending {
            ending = true
            NSWorkspace.shared.notificationCenter.removeObserver(self)
            panel.close()
            controls.audio.shutdown { sender.reply(toApplicationShouldTerminate:true) }
        }
        return .terminateLater
    }
}
