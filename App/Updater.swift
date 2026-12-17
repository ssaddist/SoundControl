import AppKit
import CryptoKit

struct Release: Decodable {
    struct Asset: Decodable {
        let name: String
        let browserDownloadUrl: URL
        let digest: String?
    }

    let tagName: String
    let assets: [Asset]

    var version: String { tagName.hasPrefix("v") ? String(tagName.dropFirst()) : tagName }
    var dmg: Asset? { assets.first { $0.name.hasSuffix(".dmg") } }

    func isNewer(than current: String) -> Bool {
        version.compare(current, options: .numeric) == .orderedDescending
    }
}

enum UpdateError: Error {
    case badResponse, noChecksum, checksumMismatch, wrongApp, toolFailed
}

final class Updater: ObservableObject {
    static let shared = Updater()
    static let releasesPage = URL(string: "https://github.com/ssaddist/SoundControl/releases/latest")!
    private static let api = URL(string: "https://api.github.com/repos/ssaddist/SoundControl/releases/latest")!

    enum State { case idle, checking, upToDate, installing, checkFailed, installFailed }

    @Published private(set) var state = State.idle
    @Published private(set) var available: Release?
    private var timer: Timer?

    private var currentVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    }

    func start() {
        let t = Timer(timeInterval: 3600, repeats: true) { [weak self] _ in self?.checkIfDue() }
        t.tolerance = 600
        RunLoop.main.add(t, forMode: .common)
        timer = t
        check()
    }

    private func checkIfDue() {
        let last = UserDefaults.standard.object(forKey: "lastUpdateCheck") as? Date ?? .distantPast
        if Date().timeIntervalSince(last) >= 86400 { check() }
    }

    func check() {
        guard state != .checking, state != .installing else { return }
        state = .checking
        Task { @MainActor in
            do {
                let release = try await Self.latest()
                available = release.isNewer(than: currentVersion) && release.dmg != nil ? release : nil
                state = available == nil ? .upToDate : .idle
                UserDefaults.standard.set(Date(), forKey: "lastUpdateCheck")
            } catch {
                state = .checkFailed
            }
        }
    }

    func install() {
        guard state != .installing, let release = available, let asset = release.dmg else { return }
        state = .installing
        let target = Bundle.main.bundleURL
        Task.detached {
            do {
                let (file, response) = try await URLSession.shared.download(from: asset.browserDownloadUrl)
                defer { try? FileManager.default.removeItem(at: file) }
                guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw UpdateError.badResponse }
                try Self.apply(dmg: file, digest: asset.digest, version: release.version, target: target)
                await MainActor.run { Self.relaunch(target) }
            } catch {
                await MainActor.run {
                    self.state = .installFailed
                    NSWorkspace.shared.open(Self.releasesPage)
                }
            }
        }
    }

    static func latest() async throws -> Release {
        var request = URLRequest(url: api, cachePolicy: .reloadIgnoringLocalCacheData)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw UpdateError.badResponse }
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return try decoder.decode(Release.self, from: data)
    }

    static func apply(dmg: URL, digest: String?, version: String, target: URL) throws {
        guard let digest, digest.hasPrefix("sha256:") else { throw UpdateError.noChecksum }
        let hash = SHA256.hash(data: try Data(contentsOf: dmg)).map { String(format: "%02x", $0) }.joined()
        guard digest == "sha256:" + hash else { throw UpdateError.checksumMismatch }

        let fm = FileManager.default
        let work = try fm.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: target, create: true)
        defer { try? fm.removeItem(at: work) }
        let mount = work.appendingPathComponent("mount")
        try fm.createDirectory(at: mount, withIntermediateDirectories: true)
        try run("/usr/bin/hdiutil", ["attach", dmg.path, "-nobrowse", "-readonly", "-noautoopen", "-mountpoint", mount.path])
        defer { try? run("/usr/bin/hdiutil", ["detach", mount.path, "-force"]) }

        let staged = work.appendingPathComponent(target.lastPathComponent)
        try fm.copyItem(at: mount.appendingPathComponent("Sound Control.app"), to: staged)
        try run("/usr/bin/codesign", ["--verify", "--deep", "--strict", staged.path])
        let info = NSDictionary(contentsOf: staged.appendingPathComponent("Contents/Info.plist"))
        guard info?["CFBundleIdentifier"] as? String == "com.soundcontrol.app",
              info?["CFBundleShortVersionString"] as? String == version else { throw UpdateError.wrongApp }
        _ = try fm.replaceItemAt(target, withItemAt: staged)
    }

    private static func run(_ tool: String, _ arguments: [String]) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw UpdateError.toolFailed }
    }

    private static func relaunch(_ app: URL) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", "while kill -0 \"$1\" 2>/dev/null; do sleep 0.2; done; open \"$0\"",
                             app.path, String(ProcessInfo.processInfo.processIdentifier)]
        try? process.run()
        NSApp.terminate(nil)
    }
}
