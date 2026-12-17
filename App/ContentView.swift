import SwiftUI

struct ContentView: View {
    @EnvironmentObject var model: SoundModel
    @ObservedObject private var updater = Updater.shared

    private var p: Palette { model.palette }
    private var s: Strings { model.strings }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header.padding(.horizontal, 10).padding(.top, 8).padding(.bottom, 4)
            Card { devicesSection }
            SectionLabel(text: s.apps).padding(.leading, 16).padding(.top, 6)
            Card { appsSection }
            if let release = updater.available {
                Button(updater.state == .installing ? s.updating : s.updateTo(release.version), action: updater.install)
                    .buttonStyle(AccentButtonStyle(filled: true))
                    .disabled(updater.state == .installing)
                    .frame(maxWidth: .infinity)
            }
            HStack(spacing: 8) {
                FooterButton(title: s.settings, systemImage: "gearshape") { SettingsWindow.shared.show(model: model) }
                FooterButton(title: s.quit, systemImage: "power", action: quit)
            }
            .padding(.top, 4)
        }
        .padding(p.windowInset)
        .frame(width: 380)
        .foregroundStyle(p.text)
        .background(p.background.opacity(1 - model.transparency))
        .background(WindowRounder(radius: p.windowRadius))
        .environment(\.palette, p)
        .environment(\.strings, s)
        .environment(\.liquidGlass, model.liquidGlass)
        .environment(\.surfaceOpacity, 1 - model.transparency)
        .preferredColorScheme(.dark)
        .onAppear { model.refreshDevices() }
    }

    private var header: some View {
        HStack(spacing: 10) {
            if let icon = NSApp.applicationIconImage {
                Image(nsImage: icon).resizable().frame(width: 34, height: 34)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text("Sound Control").font(.system(size: 15, weight: .bold))
                Text(s.subtitle).font(.system(size: 11)).foregroundStyle(p.text3)
            }
        }
    }

    private var devicesSection: some View {
        VStack(spacing: 14) {
            VStack(spacing: 10) {
                DeviceRow(icon: "speaker.wave.2", title: s.output,
                          selection: model.outputs.first { $0.id == model.outputID }?.name ?? "—",
                          options: model.outputs.map { ($0.uid, $0.name) }) { uid in
                    if let d = model.outputs.first(where: { $0.uid == uid }) { model.setOutput(d.id) }
                }
                LevelRow(value: model.outputVolume, range: 1, onChange: model.setOutputVolume)
            }
            Rectangle().fill(p.cardStroke).frame(height: 1)
            VStack(spacing: 10) {
                DeviceRow(icon: "mic", title: s.microphone,
                          selection: model.inputs.first { $0.uid == model.micUID }?.name ?? "—",
                          options: model.inputs.map { ($0.uid, $0.name) }, onSelect: model.setMic)
                LevelRow(value: model.inputVolume, range: 1, onChange: model.setInputVolume)
            }
            Rectangle().fill(p.cardStroke).frame(height: 1)
            DeviceRow(icon: "bell", title: s.systemSounds,
                      selection: model.outputs.first { $0.id == model.systemOutputID }?.name ?? "—",
                      options: model.outputs.map { ($0.uid, $0.name) }) { uid in
                if let d = model.outputs.first(where: { $0.uid == uid }) { model.setSystemOutput(d.id) }
            }
        }
        .padding(16)
    }

    @ViewBuilder private var appsSection: some View {
        VStack(alignment: .leading, spacing: 18) {
            if model.apps.isEmpty {
                Text(s.noApps).font(.system(size: 12)).foregroundStyle(p.text3)
                    .frame(maxWidth: .infinity).padding(.vertical, 8)
            }
            ForEach(model.apps) { AppRow(app: $0) }
            if !model.driverInstalled && !model.apps.isEmpty {
                Text(s.driverHint).font(.system(size: 11)).foregroundStyle(p.text3)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(16)
    }

    private func quit() {
        if model.driverInstalled && model.hasMuteRules {
            let alert = NSAlert()
            alert.messageText = s.quitTitle
            alert.informativeText = s.quitMessage
            alert.addButton(withTitle: s.quit)
            alert.addButton(withTitle: s.cancel)
            NSApp.activate(ignoringOtherApps: true)
            guard alert.runModal() == .alertFirstButtonReturn else { return }
        }
        NSApp.terminate(nil)
    }
}

struct DeviceRow: View {
    let icon: String
    let title: String
    let selection: String
    let options: [(String, String)]
    let onSelect: (String) -> Void
    @Environment(\.palette) private var p

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: icon).font(.system(size: 12)).foregroundStyle(p.text2).frame(width: 18)
            Text(title).font(.system(size: 13, weight: .medium))
            Spacer(minLength: 8)
            PickerMenu(selection: selection, options: options, onSelect: onSelect).frame(maxWidth: 220)
        }
    }
}

struct PickerMenu: View {
    let selection: String
    let options: [(String, String)]
    let onSelect: (String) -> Void
    var tint: Color? = nil
    @Environment(\.palette) private var p

    var body: some View {
        Menu {
            ForEach(options, id: \.0) { option in
                Button(option.1) { onSelect(option.0) }
            }
        } label: {
            HStack(spacing: 6) {
                Text(selection).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 0)
                Image(systemName: "chevron.up.chevron.down").font(.system(size: 9, weight: .semibold))
            }
            .font(.system(size: 12))
            .foregroundStyle(tint ?? p.text)
            .padding(.horizontal, 12).padding(.vertical, 7)
            .background(Capsule().fill(p.control))
            .contentShape(Capsule())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
    }
}

struct LevelRow: View {
    let value: Double
    let range: Double
    let onChange: (Double) -> Void
    var muted = false
    var onToggleMute: (() -> Void)? = nil
    @Environment(\.palette) private var p
    @Environment(\.strings) private var s

    var body: some View {
        HStack(spacing: 10) {
            if let onToggleMute {
                Button(action: onToggleMute) {
                    Image(systemName: muted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(muted ? p.onAccent : p.text2)
                        .frame(width: 24, height: 24)
                        .background(Circle().fill(muted ? p.accent : p.control))
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .help(muted ? s.unmute : s.mute)
                .accessibilityLabel(muted ? s.unmute : s.mute)
            }
            LevelSlider(value: value, range: range, onChange: onChange, dimmed: muted)
            Text("\(Int((value * 100).rounded()))%")
                .font(p.number(12)).monospacedDigit()
                .foregroundStyle(muted ? p.text3 : p.text2)
                .frame(width: 40, alignment: .trailing)
        }
    }
}

struct AppRow: View {
    let app: AppEntry
    @EnvironmentObject var model: SoundModel
    @Environment(\.palette) private var p
    @Environment(\.strings) private var s

    private var setting: AppSetting { model.setting(app.id) }

    private var micTitle: String {
        switch setting.mic {
        case "": return s.defaultMic
        case AppSetting.muteMic: return s.muteMic
        default: return model.inputs.first { $0.uid == setting.mic }?.name ?? s.defaultMic
        }
    }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            ZStack(alignment: .bottomTrailing) {
                if let icon = app.icon { Image(nsImage: icon).resizable().frame(width: 32, height: 32) }
                if app.isRecording {
                    Circle().fill(p.accent).frame(width: 8, height: 8)
                        .overlay(Circle().stroke(p.card, lineWidth: 2))
                        .help(s.recording)
                }
            }
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Text(app.name).font(.system(size: 13, weight: .semibold)).lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: 6)
                    if model.driverInstalled {
                        PickerMenu(selection: micTitle,
                                   options: [("", s.defaultMic)] + model.inputs.map { ($0.uid, $0.name) } + [(AppSetting.muteMic, s.muteMic)],
                                   onSelect: { uid in model.update(app.id) { $0.mic = uid } },
                                   tint: setting.mic == AppSetting.muteMic ? p.accent : nil)
                            .frame(maxWidth: 150)
                    }
                }
                LevelRow(value: setting.gain, range: model.maxGain,
                         onChange: { v in model.update(app.id) { $0.gain = (v * 100).rounded() / 100 } },
                         muted: setting.muted,
                         onToggleMute: { model.update(app.id) { $0.muted.toggle() } })
                if SoundModel.voiceApps.contains(app.id) && model.isTapped(app.id) {
                    Warning(text: s.echoWarning)
                }
                if model.driverInstalled && !setting.mic.isEmpty && app.readsPhysicalMic {
                    Warning(text: s.directMicWarning)
                }
            }
        }
    }
}

struct Warning: View {
    let text: String
    @Environment(\.palette) private var p

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: "exclamationmark.triangle").foregroundStyle(p.warning)
            Text(text).foregroundStyle(p.text2).fixedSize(horizontal: false, vertical: true)
        }
        .font(.system(size: 11))
    }
}
