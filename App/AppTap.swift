import CoreAudio
import Foundation

final class AppTap {
    private var tapID = AudioObjectID(kAudioObjectUnknown)
    private var aggregateID = AudioObjectID(kAudioObjectUnknown)
    private var procID: AudioDeviceIOProcID?
    private let gain: UnsafeMutablePointer<Float>
    let processes: Set<AudioObjectID>
    let outputUID: String

    init?(processes: [AudioObjectID], outputUID: String, gain value: Float) {
        self.processes = Set(processes)
        self.outputUID = outputUID
        gain = .allocate(capacity: 2)
        gain.initialize(repeating: value, count: 2)

        let description = CATapDescription(processes: processes, deviceUID: outputUID, stream: 0)
        description.uuid = UUID()
        description.muteBehavior = .mutedWhenTapped
        description.isPrivate = true
        description.name = "Sound Control"
        guard AudioHardwareCreateProcessTap(description, &tapID) == noErr else { return nil }

        let aggregate: [String: Any] = [
            kAudioAggregateDeviceNameKey: "Sound Control Tap",
            kAudioAggregateDeviceUIDKey: CA.tapPrefix + UUID().uuidString,
            kAudioAggregateDeviceMainSubDeviceKey: outputUID,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: outputUID]],
            kAudioAggregateDeviceTapListKey: [[kAudioSubTapDriftCompensationKey: false,
                                               kAudioSubTapUIDKey: description.uuid.uuidString]],
        ]
        guard AudioHardwareCreateAggregateDevice(aggregate as CFDictionary, &aggregateID) == noErr else { return nil }

        let g = gain
        let err = AudioDeviceCreateIOProcIDWithBlock(&procID, aggregateID, nil) { _, input, _, output, _ in
            AppTap.render(input: input, output: output, gain: g)
        }
        guard err == noErr, AudioDeviceStart(aggregateID, procID) == noErr else { return nil }
    }

    func setGain(_ value: Float) { gain.pointee = value }

    private static func render(input: UnsafePointer<AudioBufferList>, output: UnsafeMutablePointer<AudioBufferList>,
                               gain: UnsafeMutablePointer<Float>) {
        let target = gain[0], start = gain[1]
        gain[1] = target
        var outs: [(UnsafeMutablePointer<Float>, Int, Int)] = []
        for b in UnsafeMutableAudioBufferListPointer(output) {
            guard let p = b.mData?.assumingMemoryBound(to: Float.self), b.mNumberChannels > 0 else { continue }
            memset(p, 0, Int(b.mDataByteSize))
            let n = Int(b.mNumberChannels)
            for c in 0..<n { outs.append((p + c, n, Int(b.mDataByteSize) / 4 / n)) }
        }
        var ins: [(UnsafeMutablePointer<Float>, Int, Int)] = []
        for b in UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input)) {
            guard let p = b.mData?.assumingMemoryBound(to: Float.self), b.mNumberChannels > 0 else { continue }
            let n = Int(b.mNumberChannels)
            for c in 0..<n { ins.append((p + c, n, Int(b.mDataByteSize) / 4 / n)) }
        }
        guard !outs.isEmpty, !ins.isEmpty, target > 0 || start > 0 else { return }
        let tapChannels = ins.suffix(outs.count)
        for (i, src) in tapChannels.enumerated() {
            let dst = outs[i]
            let frames = min(src.2, dst.2)
            guard frames > 0 else { continue }
            let step = (target - start) / Float(frames)
            for f in 0..<frames {
                let g = start + step * Float(f)
                dst.0[f * dst.1] = max(-1, min(1, src.0[f * src.1] * g))
            }
        }
    }

    private func teardown() {
        if let procID {
            AudioDeviceStop(aggregateID, procID)
            AudioDeviceDestroyIOProcID(aggregateID, procID)
        }
        if aggregateID != kAudioObjectUnknown { AudioHardwareDestroyAggregateDevice(aggregateID) }
        if tapID != kAudioObjectUnknown { AudioHardwareDestroyProcessTap(tapID) }
        procID = nil
        aggregateID = AudioObjectID(kAudioObjectUnknown)
        tapID = AudioObjectID(kAudioObjectUnknown)
    }

    deinit {
        teardown()
        gain.deallocate()
    }
}
