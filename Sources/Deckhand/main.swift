import AppKit
import SwiftUI

struct DeckhandApp: App {
    @StateObject private var model = AppModel.shared

    var body: some Scene {
        MenuBarExtra {
            MenuBarView().environmentObject(model)
        } label: {
            MenuBarLabel(model: model)
        }
        .menuBarExtraStyle(.window)

        Window("Deckhand", id: "manager") {
            ManagerView().environmentObject(model)
                .frame(minWidth: 820, minHeight: 460)
                // Shows a Dock icon only while the window is open.
                .onAppear { NSApp.setActivationPolicy(.regular); NSApp.activate(ignoringOtherApps: true) }
                .onDisappear { NSApp.setActivationPolicy(.accessory) }
        }
        .defaultSize(width: 1080, height: 680)
    }
}

struct MenuBarLabel: View {
    @ObservedObject var model: AppModel
    var body: some View {
        if let icon = menuBarIcon(model.snapshot.activity) { Image(nsImage: icon) } else { Image(systemName: "terminal") }
        Text("\(times(model.snapshot.activity.last?.ratio))  \(dollars(model.snapshot.today))")
    }
}

if CommandLine.arguments.count == 3, CommandLine.arguments[1] == "--snapshot" {
    MainActor.assumeIsolated { renderSnapshots(to: URL(fileURLWithPath: CommandLine.arguments[2])) }
} else {
    DeckhandApp.main()
}
