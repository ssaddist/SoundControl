import AppKit
import CoreAudio
import ServiceManagement

struct AppSetting: Codable, Equatable {
    var gain: Double = 1
    var muted = false
    var mic = ""

    static let muteMic = "mute"
    var isDefault: Bool { gain == 1 && !muted && mic.isEmpty }
}

struct AppEntry: Identifiable {
    let id: String
    let name: String
    let icon: NSImage?
    let processes: [AudioObjectID]
    let isPlaying: Bool
    let isRecording: Bool
    let readsPhysicalMic: Bool
}

final class SoundModel: ObservableObject {
    @Published var devices: [AudioDevice] = []
    @Published var apps: [AppEntry] = []
    @Published var outputID: AudioObjectID?
    @Published var systemOutputID: AudioObjectID?
    @Published var micUID: String = ""
    @Published var outputVolume: Double = 0
    @Published var inputVolume: Double = 0
    @Published var driverInstalled = false
    @Published var busy = false
    @Published var actionError: String?
    @Published private(set) var settings: [String: AppSetting]
    @Published var boostEnabled: Bool {
        didSet {
            UserDefaults.standard.set(boostEnabled, forKey: "boost")
            if !boostEnabled { for (k, v) in settings where v.gain > 1 { settings[k]?.gain = 1 } ; save(); syncTaps() }
        }
    }
    @Published var transparency: Double {
        didSet { UserDefaults.standard.set(transparency, forKey: "transparency") }
    }
    @Published var liquidGlass: Double {
        didSet { UserDefaults.standard.set(liquidGlass, forKey: "glassAmount") }
    }
    @Published var showInDock: Bool {
        didSet { UserDefaults.standard.set(showInDock, forKey: "showInDock"); applyDock() }
    }
    @Published var launchAtLogin: Bool {
        didSet {
            guard launchAtLogin != oldValue else { return }
            do { launchAtLogin ? try SMAppService.mainApp.register() : try SMAppService.mainApp.unregister() }
            catch { actionError = error.localizedDescription }
        }
    }
    @Published var language: AppLanguage {
        didSet { UserDefaults.standard.set(language.rawValue, forKey: "language") }
    }
    var strings: Strings { language.strings }
    let palette = Palette.ember

    static let voiceApps: Set<String> = ["com.hnc.Discord", "com.microsoft.teams2", "com.microsoft.teams", "us.zoom.xos",
                                         "com.apple.FaceTime", "com.tinyspeck.slackmacgap", "com.skype.skype", "com.cisco.webexmeetingsapp"]

    private var taps: [String: AppTap] = [:]
    private let router = MicRouter()
    private var timer: Timer?
    private var micListening: AudioObjectID?

    var maxGain: Double { boostEnabled ? 2 : 1 }
    var inputs: [AudioDevice] { devices.filter { $0.hasInput && !$0.isVirtualMic } }
    var outputs: [AudioDevice] { devices.filter(\.hasOutput) }
    var hasMuteRules: Bool { settings.values.contains { $0.mic == AppSetting.muteMic } }

    init() {
        let d = UserDefaults.standard
        settings = (try? JSONDecoder().decode([String: AppSetting].self, from: d.data(forKey: "apps") ?? Data())) ?? [:]
        boostEnabled = d.bool(forKey: "boost")
        showInDock = d.bool(forKey: "showInDock")
        transparency = min(max(d.object(forKey: "transparency") as? Double ?? 0.12, 0), 0.5)
        liquidGlass = min(max(d.object(forKey: "glassAmount") as? Double ?? 0.75, 0), 1)
        launchAtLogin = SMAppService.mainApp.status == .enabled
        language = AppLanguage(rawValue: d.string(forKey: "language") ?? "") ?? AppLanguage.system
        micUID = d.string(forKey: "micUID") ?? ""

        for selector in [kAudioHardwarePropertyDevices, kAudioHardwarePropertyDefaultOutputDevice,
                         kAudioHardwarePropertyDefaultSystemOutputDevice, kAudioHardwarePropertyDefaultInputDevice] {
            CA.listen(CA.system, selector) { [weak self] in self?.refreshDevices() }
        }
        CA.listen(CA.system, kAudioHardwarePropertyProcessObjectList) { [weak self] in self?.refreshApps() }
        timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in self?.refreshApps(); self?.readVolumes() }
        DispatchQueue.main.async { self.applyDock() }
        refreshDevices()
    }

    func setting(_ bundle: String) -> AppSetting { settings[bundle] ?? AppSetting() }

    func update(_ bundle: String, _ change: (inout AppSetting) -> Void) {
        var s = setting(bundle)
        change(&s)
        settings[bundle] = s.isDefault ? nil : s
        save()
        syncTaps()
        syncMic()
    }

    private func save() {
        UserDefaults.standard.set(try? JSONEncoder().encode(settings), forKey: "apps")
    }

    func refreshDevices() {
        devices = AudioDevice.all()
        outputID = AudioDevice.defaultID(kAudioHardwarePropertyDefaultOutputDevice)
        systemOutputID = AudioDevice.defaultID(kAudioHardwarePropertyDefaultSystemOutputDevice)
        driverInstalled = CA.device(uid: CA.micUID) != nil
        if !inputs.contains(where: { $0.uid == micUID }) {
            let current = AudioDevice.defaultID(kAudioHardwarePropertyDefaultInputDevice)
            micUID = inputs.first { $0.id == current }?.uid ?? inputs.first?.uid ?? ""
        }
        if driverInstalled, let mic = CA.device(uid: CA.micUID) {
            if micListening != mic {
                micListening = mic
                AudioDevice.setDefault(kAudioHardwarePropertyDefaultInputDevice, mic)
                CA.listen(mic, kAudioDevicePropertyDeviceIsRunningSomewhere) { [weak self] in self?.syncMic() }
            }
        }
        readVolumes()
        refreshApps()
        syncMic()
    }

    func readVolumes() {
        if let outputID { outputVolume = Double(AudioDevice.volume(outputID, input: false) ?? 1) }
        if let mic = inputs.first(where: { $0.uid == micUID }) { inputVolume = Double(AudioDevice.volume(mic.id, input: true) ?? 1) }
    }

    func setOutput(_ id: AudioObjectID) { AudioDevice.setDefault(kAudioHardwarePropertyDefaultOutputDevice, id) }
    func setSystemOutput(_ id: AudioObjectID) { AudioDevice.setDefault(kAudioHardwarePropertyDefaultSystemOutputDevice, id) }

    func setMic(_ uid: String) {
        micUID = uid
        UserDefaults.standard.set(uid, forKey: "micUID")
        if !driverInstalled, let id = CA.device(uid: uid) { AudioDevice.setDefault(kAudioHardwarePropertyDefaultInputDevice, id) }
        readVolumes()
        syncMic()
    }

    func setOutputVolume(_ v: Double) {
        outputVolume = v
        if let outputID { AudioDevice.setVolume(outputID, input: false, Float(v)) }
    }

    func setInputVolume(_ v: Double) {
        inputVolume = v
        if let mic = inputs.first(where: { $0.uid == micUID }) { AudioDevice.setVolume(mic.id, input: true, Float(v)) }
    }

    static func owner(of bundle: String, in apps: [NSRunningApplication]) -> NSRunningApplication? {
        apps.filter { app in
            guard let id = app.bundleIdentifier else { return false }
            return bundle == id || bundle.hasPrefix(id + ".")
        }.max { ($0.bundleIdentifier?.count ?? 0) < ($1.bundleIdentifier?.count ?? 0) }
    }

    func refreshApps() {
        let running = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular && $0.processIdentifier != getpid() }
        let micID = CA.device(uid: CA.micUID)
        var groups: [String: (NSRunningApplication, [AudioProcess])] = [:]
        for process in AudioProcess.all() {
            let owner = SoundModel.owner(of: process.bundleID, in: running)
                ?? running.first { $0.processIdentifier == process.pid }
            guard let owner, let id = owner.bundleIdentifier else { continue }
            groups[id, default: (owner, [])].1.append(process)
        }
        apps = groups.map { id, group in
            let (app, processes) = group
            return AppEntry(id: id, name: app.localizedName ?? id, icon: app.icon,
                            processes: processes.map(\.id),
                            isPlaying: processes.contains(where: \.isRunningOutput),
                            isRecording: processes.contains(where: \.isRunningInput),
                            readsPhysicalMic: processes.contains { $0.isRunningInput && $0.inputDevices.contains { $0 != micID } })
        }
        .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        syncTaps()
    }

    func syncTaps() {
        guard let outputID, let outputUID = devices.first(where: { $0.id == outputID })?.uid else { return }
        var alive: Set<String> = []
        for app in apps {
            let s = setting(app.id)
            let gain = s.muted ? 0 : min(s.gain, maxGain)
            guard gain != 1 else { continue }
            alive.insert(app.id)
            if let tap = taps[app.id], tap.outputUID == outputUID, tap.processes == Set(app.processes) {
                tap.setGain(Float(gain))
            } else {
                taps[app.id] = nil
                taps[app.id] = AppTap(processes: app.processes, outputUID: outputUID, gain: Float(gain))
            }
        }
        for key in taps.keys where !alive.contains(key) { taps[key] = nil }
    }

    func isTapped(_ bundle: String) -> Bool { taps[bundle] != nil }

    func syncMic() {
        guard driverInstalled else { router.apply(slots: [], active: false); return }
        var slots: [String?] = [micUID.isEmpty ? nil : micUID]
        var map: [String: Int] = [:]
        for (bundle, s) in settings where !s.mic.isEmpty {
            if s.mic == AppSetting.muteMic { map[bundle] = -1; continue }
            guard s.mic != micUID, inputs.contains(where: { $0.uid == s.mic }) else { continue }
            if let i = slots.firstIndex(of: s.mic) { map[bundle] = i }
            else if slots.count < MicRouter.slotCount { slots.append(s.mic); map[bundle] = slots.count - 1 }
        }
        slots += Array(repeating: nil, count: MicRouter.slotCount - slots.count)
        CA.setMapping(map)
        let running = micListening.flatMap { CA.get($0, kAudioDevicePropertyDeviceIsRunningSomewhere, as: UInt32.self) } == 1
        router.apply(slots: slots, active: running)
    }

    func prepareForQuit() {
        guard driverInstalled, !hasMuteRules, let id = CA.device(uid: micUID) ?? inputs.first?.id else { return }
        AudioDevice.setDefault(kAudioHardwarePropertyDefaultInputDevice, id)
    }

    func applyDock() {
        NSApp.setActivationPolicy(showInDock ? .regular : .accessory)
    }

    func installDriver() {
        guard let source = Bundle.main.url(forResource: "SoundControl", withExtension: "driver")?.path else {
            actionError = strings.driverMissingFiles
            return
        }
        runPrivileged("/bin/rm -rf \(Self.halPath) && /bin/cp -R \(Self.quote(source)) /Library/Audio/Plug-Ins/HAL/ && /usr/bin/killall coreaudiod")
    }

    func uninstallDriver() {
        prepareForQuit()
        runPrivileged("/bin/rm -rf \(Self.halPath) && /usr/bin/killall coreaudiod")
    }

    private static let halPath = "/Library/Audio/Plug-Ins/HAL/SoundControl.driver"
    private static func quote(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }

    private func runPrivileged(_ command: String) {
        busy = true
        actionError = nil
        let escaped = command.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        DispatchQueue.global().async {
            var error: NSDictionary?
            NSAppleScript(source: "do shell script \"\(escaped)\" with administrator privileges")?.executeAndReturnError(&error)
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                self.busy = false
                if let error, (error[NSAppleScript.errorNumber] as? Int) != -128 {
                    self.actionError = error[NSAppleScript.errorMessage] as? String ?? self.strings.actionFailed
                }
                self.refreshDevices()
            }
        }
    }
}
