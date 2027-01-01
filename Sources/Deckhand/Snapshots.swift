import AppKit
import SwiftUI

/// `Deckhand --snapshot <folder>` draws the views to PNG files, to check the layout without a screen recording.
@MainActor
func renderSnapshots(to folder: URL) {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    let model = AppModel.shared
    let deadline = Date(timeIntervalSinceNow: 50)
    while !model.hasScanned && Date() < deadline { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.1)) }
    let size = NSSize(width: 1180, height: 760)
    draw(ManagerView().environmentObject(model), size: size, to: folder.appendingPathComponent("models.png"))
    model.modelFilter = "opus-5-5"; model.sort = .cost
    draw(ManagerView().environmentObject(model), size: size, to: folder.appendingPathComponent("filtered.png"))
    model.modelFilter = nil; model.sort = .recent
    if let s = model.recent.first { model.selection = [s.id] }
    draw(MenuBarView().environmentObject(model), size: nil, to: folder.appendingPathComponent("menu.png"))
    draw(MenuBarView().environmentObject(model).environment(\.colorScheme, .light), size: nil, light: true, to: folder.appendingPathComponent("menu-light.png"))
    draw(HStack(spacing: 4) { MenuBarLabel(model: model) }.padding(6), size: nil, to: folder.appendingPathComponent("label.png"))
    draw(ManagerView().environmentObject(model), size: NSSize(width: 1080, height: 680), to: folder.appendingPathComponent("manager.png"))
}

@MainActor
private func draw<V: View>(_ view: V, size: NSSize?, light: Bool = false, to url: URL) {
    let host = NSHostingView(rootView: view.background(Color(nsColor: .windowBackgroundColor)))
    let window = NSWindow(contentRect: NSRect(origin: NSPoint(x: -5000, y: -5000), size: size ?? host.fittingSize),
                          styleMask: [.titled, .fullSizeContentView], backing: .buffered, defer: false)
    if light { window.appearance = NSAppearance(named: .aqua) }
    window.contentView = host
    window.orderBack(nil)
    RunLoop.main.run(until: Date(timeIntervalSinceNow: 1.5))
    guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
    host.cacheDisplay(in: host.bounds, to: rep)
    try? rep.representation(using: .png, properties: [:])?.write(to: url)
    window.orderOut(nil)
}
