import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    var model: SoundModel?
    private var sigterm: DispatchSourceSignal?

    func applicationDidFinishLaunching(_ notification: Notification) {
        signal(SIGTERM, SIG_IGN)
        sigterm = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        sigterm?.setEventHandler { NSApp.terminate(nil) }
        sigterm?.resume()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if let model { SettingsWindow.shared.show(model: model) }
        return false
    }

    func applicationWillTerminate(_ notification: Notification) { model?.prepareForQuit() }
}

@main
struct SoundControlApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var model = SoundModel()

    init() { Updater.shared.start() }

    var body: some Scene {
        MenuBarExtra {
            ContentView().environmentObject(model).onAppear { delegate.model = model }
        } label: {
            Image(systemName: "speaker.wave.2.fill").onAppear { delegate.model = model }
        }
        .menuBarExtraStyle(.window)
    }
}
