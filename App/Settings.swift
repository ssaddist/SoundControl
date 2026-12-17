import SwiftUI
import AppKit
import Combine

final class SettingsWindow {
    static let shared = SettingsWindow()
    private var window: NSWindow?
    private var titleSub: AnyCancellable?

    func show(model: SoundModel) {
        if window == nil {
            titleSub = model.$language.sink { [weak self] lang in self?.window?.title = lang.strings.settings }
            let host = NSHostingController(rootView: SettingsView().environmentObject(model))
            host.sizingOptions = .preferredContentSize
            let w = NSWindow(contentViewController: host)
            w.styleMask = [.titled, .closable, .fullSizeContentView]
            w.titlebarAppearsTransparent = true
            w.titleVisibility = .hidden
            w.isMovableByWindowBackground = true
            w.isReleasedWhenClosed = false
            w.center()
            window = w
        }
        window?.title = model.strings.settings
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}

struct SettingsView: View {
    @EnvironmentObject var model: SoundModel
    @ObservedObject private var updater = Updater.shared

    private var p: Palette { model.palette }
    private var s: Strings { model.strings }
    private var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            HStack(spacing: 12) {
                if let icon = NSApp.applicationIconImage {
                    Image(nsImage: icon).resizable().frame(width: 40, height: 40)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(s.settings).font(.system(size: 20, weight: .bold))
                    Text("Sound Control · \(s.version) \(version)").font(.system(size: 11)).foregroundStyle(p.text3)
                }
            }

            section(s.general) {
                Card {
                    ToggleRow(title: s.boost, hint: s.boostHint, isOn: $model.boostEnabled)
                    divider
                    ToggleRow(title: s.launchAtLogin, isOn: $model.launchAtLogin)
                    divider
                    ToggleRow(title: s.showInDock, isOn: $model.showInDock)
                }
            }

            section(s.appearance) {
                Card {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(s.transparency).font(.system(size: 13, weight: .medium))
                        LevelRow(value: model.transparency, range: 0.5) { model.transparency = ($0 * 100).rounded() / 100 }
                    }
                    .padding(.horizontal, 16).padding(.vertical, 12)
                    if #available(macOS 26, *) {
                        divider
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Liquid Glass").font(.system(size: 13, weight: .medium))
                            LevelRow(value: model.liquidGlass, range: 1) { model.liquidGlass = ($0 * 100).rounded() / 100 }
                        }
                        .padding(.horizontal, 16).padding(.vertical, 12)
                    }
                }
            }

            section(s.virtualMic) {
                Card {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Circle().fill(model.driverInstalled ? p.accent : p.text3).frame(width: 7, height: 7)
                            Text(model.driverInstalled ? s.installed : s.notInstalled).font(.system(size: 13, weight: .medium))
                            Spacer()
                            Button(model.busy ? s.working : (model.driverInstalled ? s.uninstall : s.install)) {
                                model.driverInstalled ? model.uninstallDriver() : model.installDriver()
                            }
                            .buttonStyle(AccentButtonStyle(filled: !model.driverInstalled))
                            .disabled(model.busy)
                        }
                        Text(s.installHint).font(.system(size: 11)).foregroundStyle(p.text3)
                            .fixedSize(horizontal: false, vertical: true)
                        if let err = model.actionError {
                            Text(err).font(.system(size: 11)).foregroundStyle(p.danger)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .padding(16)
                }
            }

            section(s.updates) {
                Card {
                    HStack {
                        Text(updateStatus).font(.system(size: 13, weight: .medium))
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer()
                        Button(updateAction) {
                            updater.available == nil ? updater.check() : updater.install()
                        }
                        .buttonStyle(AccentButtonStyle(filled: updater.available != nil))
                        .disabled(updater.state == .checking || updater.state == .installing)
                    }
                    .padding(16)
                }
            }

            section(s.language) {
                Card {
                    ForEach(Array(AppLanguage.allCases.enumerated()), id: \.element) { index, lang in
                        if index > 0 { divider }
                        Button { model.language = lang } label: {
                            HStack {
                                Text(lang.nativeName).font(.system(size: 13, weight: .medium))
                                Spacer()
                                if model.language == lang {
                                    Image(systemName: "checkmark").font(.system(size: 12, weight: .bold)).foregroundStyle(p.accent)
                                }
                            }
                            .padding(.horizontal, 16).padding(.vertical, 12)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(.horizontal, 24)
        .padding(.top, 40)
        .padding(.bottom, 24)
        .frame(width: 440, alignment: .leading)
        .foregroundStyle(p.text)
        .background(p.background.ignoresSafeArea())
        .environment(\.palette, p)
        .environment(\.strings, s)
        .environment(\.liquidGlass, model.liquidGlass)
        .preferredColorScheme(.dark)
    }

    private var updateStatus: String {
        switch updater.state {
        case .checking: return s.checking
        case .installing: return s.updating
        case .checkFailed: return s.checkFailed
        case .installFailed: return s.installFailed
        case .upToDate: return s.upToDate
        case .idle: return updater.available.map { s.updateAvailable($0.version) } ?? s.updates
        }
    }

    private var updateAction: String {
        updater.available.map { s.updateTo($0.version) } ?? s.check
    }

    private var divider: some View { Rectangle().fill(p.cardStroke).frame(height: 1).padding(.horizontal, 16) }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionLabel(text: title).padding(.leading, 16)
            content()
        }
    }
}

struct ToggleRow: View {
    let title: String
    var hint: String? = nil
    @Binding var isOn: Bool
    @Environment(\.palette) private var p

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.system(size: 13, weight: .medium))
                if let hint {
                    Text(hint).font(.system(size: 11)).foregroundStyle(p.text3).fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 12)
            Toggle(title, isOn: $isOn).toggleStyle(PillToggleStyle())
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
    }
}

struct AccentButtonStyle: ButtonStyle {
    let filled: Bool
    @Environment(\.palette) private var p

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(filled ? p.onAccent : p.text)
            .padding(.horizontal, 16).padding(.vertical, 7)
            .glassCapsule(fallback: filled ? p.accent : p.control, tint: filled ? p.accent : nil)
            .opacity(configuration.isPressed ? 0.8 : 1)
    }
}
