import CoreAudio
import Foundation

final class MicCapture {
    let uid: String
    private let deviceID: AudioObjectID
    private var procID: AudioDeviceIOProcID?
    private let state: UnsafeMutablePointer<Float>

    init?(uid: String, ring: SampleRing) {
        guard let id = CA.device(uid: uid) else { return nil }
        self.uid = uid
        deviceID = id
        state = .allocate(capacity: 3)
        state.initialize(repeating: 0, count: 3)
        let step = Float(AudioDevice.nominalRate(id) / 48000)
        let s = state
        let err = AudioDeviceCreateIOProcIDWithBlock(&procID, id, nil) { _, input, _, _, _ in
            StereoInput.each(input) { _, l, r in
                while s[0] <= 1 {
                    ring.write(left: s[1] + (l - s[1]) * s[0], right: s[2] + (r - s[2]) * s[0])
                    s[0] += step
                }
                s[0] -= 1
                s[1] = l
                s[2] = r
            }
        }
        guard err == noErr, AudioDeviceStart(id, procID) == noErr else { return nil }
    }

    deinit {
        if let procID {
            AudioDeviceStop(deviceID, procID)
            AudioDeviceDestroyIOProcID(deviceID, procID)
        }
        state.deallocate()
    }
}

final class MicRouter {
    static let slotCount = 4
    private let rings = (0..<MicRouter.slotCount).map { _ in SampleRing(frames: 48000) }
    private var captures: [Int: MicCapture] = [:]
    private var busID = AudioObjectID(kAudioObjectUnknown)
    private var busProc: AudioDeviceIOProcID?
    private let used: UnsafeMutablePointer<Bool>

    init() {
        used = .allocate(capacity: MicRouter.slotCount)
        used.initialize(repeating: false, count: MicRouter.slotCount)
    }

    func apply(slots: [String?], active: Bool) {
        let wanted = active ? slots : Array(repeating: nil, count: MicRouter.slotCount)
        for i in 0..<MicRouter.slotCount {
            let uid = i < wanted.count ? wanted[i] : nil
            if captures[i]?.uid != uid {
                captures[i] = nil
                if let uid { captures[i] = MicCapture(uid: uid, ring: rings[i]) }
            }
            used[i] = captures[i] != nil
        }
        active ? startBus() : stopBus()
    }

    private func startBus() {
        guard busProc == nil, let id = CA.device(uid: CA.busUID) else { return }
        busID = id
        let rings = self.rings, used = self.used
        let err = AudioDeviceCreateIOProcIDWithBlock(&busProc, id, nil) { _, _, _, output, _ in
            for b in UnsafeMutableAudioBufferListPointer(output) {
                guard let p = b.mData?.assumingMemoryBound(to: Float.self) else { continue }
                let channels = Int(b.mNumberChannels)
                let frames = Int(b.mDataByteSize) / 4 / max(1, channels)
                memset(p, 0, Int(b.mDataByteSize))
                for slot in 0..<MicRouter.slotCount where used[slot] && slot * 2 + 1 < channels {
                    rings[slot].read(into: p, frames: frames, stride: channels, channel: slot * 2, maxLatency: 4800)
                }
            }
        }
        if err != noErr || AudioDeviceStart(id, busProc) != noErr { stopBus() }
    }

    private func stopBus() {
        guard let busProc else { return }
        AudioDeviceStop(busID, busProc)
        AudioDeviceDestroyIOProcID(busID, busProc)
        self.busProc = nil
    }

    deinit {
        stopBus()
        used.deallocate()
    }
}
