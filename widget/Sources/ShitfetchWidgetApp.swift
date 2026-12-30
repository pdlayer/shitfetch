import SwiftUI
import WidgetKit

@main
struct ShitfetchWidgetApp: App {
    var body: some Scene {
        WindowGroup("Shitfetch Widget") {
            ContentView()
        }
        .windowResizability(.contentSize)
    }
}

struct ContentView: View {
    @State private var status = "Click Refresh to redraw the widget now."

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "terminal.fill")
                .font(.system(size: 36))
                .foregroundStyle(.cyan)
            Text("shitfetch widget")
                .font(.title2.bold())
            Text("The widget is ready. Open the macOS widget gallery (right-click the desktop → Edit Widgets), find shitfetch, and drag it onto the desktop or into Notification Center.")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
                .frame(maxWidth: 340)
            Button("Refresh Data") {
                refresh()
            }
            .keyboardShortcut(.defaultAction)
            Text(status)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(24)
        .frame(minWidth: 380)
    }

    private func refresh() {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let script = "\(home)/Library/Application Support/ShitfetchWidget/update-cache.sh"
        if FileManager.default.isExecutableFile(atPath: script) {
            let task = Process()
            task.executableURL = URL(fileURLWithPath: "/bin/sh")
            task.arguments = ["-c", "\"\(script)\""]
            do {
                try task.run()
                task.waitUntilExit()
                status = task.terminationStatus == 0
                    ? "Data refreshed."
                    : "Update script exited with status \(task.terminationStatus)."
            } catch {
                status = "Failed to run update: \(error.localizedDescription)"
            }
        } else {
            status = "Update script not found — reinstall the widget with widget/build.sh."
        }
        WidgetCenter.shared.reloadAllTimelines()
    }
}
