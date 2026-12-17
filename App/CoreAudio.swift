import CoreAudio
import AudioToolbox
import Foundation

enum CA {
    static let system = AudioObjectID(kAudioObjectSystemObject)
    static let micUID = "SoundControlMic_UID"
    static let busUID = "SoundControlBus_UID"
    static let tapPrefix = "SoundControlTap-"
    static let mapSelector: AudioObjectPropertySelector = 0x73636D70

    static func address(_ selector: AudioObjectPropertySelector,
                        _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    static func has(_ obj: AudioObjectID, _ selector: AudioObjectPropertySelector,
                    _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> Bool {
        var a = address(selector, scope)
        return AudioObjectHasProperty(obj, &a)
    }

    static func get<T>(_ obj: AudioObjectID, _ selector: AudioObjectPropertySelector,
                       _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal, as _: T.Type = T.self) -> T? {
        var a = address(selector, scope)
        var size = UInt32(MemoryLayout<T>.size)
        let value = UnsafeMutablePointer<T>.allocate(capacity: 1)
        defer { value.deallocate() }
        guard AudioObjectGetPropertyData(obj, &a, 0, nil, &size, value) == noErr else { return nil }
        return value.pointee
    }

    static func array<T>(_ obj: AudioObjectID, _ selector: AudioObjectPropertySelector,
                         _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal, of _: T.Type = T.self) -> [T] {
        var a = address(selector, scope)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(obj, &a, 0, nil, &size) == noErr, size > 0 else { return [] }
        let count = Int(size) / MemoryLayout<T>.stride
        let buffer = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: MemoryLayout<T>.alignment)
        defer { buffer.deallocate() }
        guard AudioObjectGetPropertyData(obj, &a, 0, nil, &size, buffer) == noErr else { return [] }
        return Array(UnsafeBufferPointer(start: buffer.assumingMemoryBound(to: T.self), count: count))
    }

    static func string(_ obj: AudioObjectID, _ selector: AudioObjectPropertySelector) -> String? {
        var a = address(selector)
        var size = UInt32(MemoryLayout<CFString?>.size)
        var value: Unmanaged<CFString>?
        guard AudioObjectGetPropertyData(obj, &a, 0, nil, &size, &value) == noErr, let value else { return nil }
        return value.takeRetainedValue() as String
    }

    @discardableResult
    static func set<T>(_ obj: AudioObjectID, _ selector: AudioObjectPropertySelector,
                       _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal, _ value: T) -> Bool {
        var a = address(selector, scope)
        return withUnsafePointer(to: value) {
            AudioObjectSetPropertyData(obj, &a, 0, nil, UInt32(MemoryLayout<T>.size), $0) == noErr
        }
    }

    static func device(uid: String) -> AudioObjectID? {
        var a = address(kAudioHardwarePropertyTranslateUIDToDevice)
        var cf = uid as CFString
        var id = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        let err = withUnsafeMutablePointer(to: &cf) {
            AudioObjectGetPropertyData(system, &a, UInt32(MemoryLayout<CFString>.size), $0, &size, &id)
        }
        return err == noErr && id != kAudioObjectUnknown ? id : nil
    }

    static func listen(_ obj: AudioObjectID, _ selector: AudioObjectPropertySelector,
                       _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal, _ block: @escaping () -> Void) {
        var a = address(selector, scope)
        AudioObjectAddPropertyListenerBlock(obj, &a, .main) { _, _ in block() }
    }

    static func setMapping(_ map: [String: Int]) {
        guard let mic = device(uid: micUID) else { return }
        var a = address(mapSelector)
        let dict = map as NSDictionary as CFDictionary
        withExtendedLifetime(dict) {
            withUnsafePointer(to: Unmanaged.passUnretained(dict)) {
                _ = AudioObjectSetPropertyData(mic, &a, 0, nil, UInt32(MemoryLayout<CFDictionary>.size), $0)
            }
        }
    }
}

struct AudioDevice: Identifiable, Hashable {
    let id: AudioObjectID
    let uid: String
    let name: String
    let hasInput: Bool
    let hasOutput: Bool

    var isVirtualMic: Bool { uid == CA.micUID }

    static func all() -> [AudioDevice] {
        CA.array(CA.system, kAudioHardwarePropertyDevices, of: AudioObjectID.self).compactMap { id in
            guard let uid = CA.string(id, kAudioDevicePropertyDeviceUID), uid != CA.busUID, !uid.hasPrefix(CA.tapPrefix) else { return nil }
            if CA.get(id, kAudioDevicePropertyIsHidden, as: UInt32.self) == 1 { return nil }
            return AudioDevice(id: id, uid: uid,
                               name: CA.string(id, kAudioObjectPropertyName) ?? uid,
                               hasInput: !CA.array(id, kAudioDevicePropertyStreams, kAudioObjectPropertyScopeInput, of: AudioObjectID.self).isEmpty,
                               hasOutput: !CA.array(id, kAudioDevicePropertyStreams, kAudioObjectPropertyScopeOutput, of: AudioObjectID.self).isEmpty)
        }
    }

    static func defaultID(_ selector: AudioObjectPropertySelector) -> AudioObjectID? {
        CA.get(CA.system, selector, as: AudioObjectID.self)
    }

    static func setDefault(_ selector: AudioObjectPropertySelector, _ id: AudioObjectID) {
        CA.set(CA.system, selector, kAudioObjectPropertyScopeGlobal, id)
    }

    static func volume(_ id: AudioObjectID, input: Bool) -> Float? {
        CA.get(id, kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
               input ? kAudioObjectPropertyScopeInput : kAudioObjectPropertyScopeOutput, as: Float32.self)
    }

    static func setVolume(_ id: AudioObjectID, input: Bool, _ value: Float) {
        CA.set(id, kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
               input ? kAudioObjectPropertyScopeInput : kAudioObjectPropertyScopeOutput, Float32(value))
    }

    static func nominalRate(_ id: AudioObjectID) -> Double {
        CA.get(id, kAudioDevicePropertyNominalSampleRate, as: Float64.self) ?? 48000
    }
}

struct AudioProcess {
    let id: AudioObjectID
    let pid: pid_t
    let bundleID: String
    let isRunningOutput: Bool
    let isRunningInput: Bool
    let inputDevices: [AudioObjectID]

    static func all() -> [AudioProcess] {
        CA.array(CA.system, kAudioHardwarePropertyProcessObjectList, of: AudioObjectID.self).compactMap { id in
            guard let pid = CA.get(id, kAudioProcessPropertyPID, as: pid_t.self) else { return nil }
            return AudioProcess(id: id, pid: pid,
                                bundleID: CA.string(id, kAudioProcessPropertyBundleID) ?? "",
                                isRunningOutput: CA.get(id, kAudioProcessPropertyIsRunningOutput, as: UInt32.self) == 1,
                                isRunningInput: CA.get(id, kAudioProcessPropertyIsRunningInput, as: UInt32.self) == 1,
                                inputDevices: CA.array(id, kAudioProcessPropertyDevices, kAudioObjectPropertyScopeInput, of: AudioObjectID.self))
        }
    }
}

final class SampleRing {
    private let capacity: Int
    private let data: UnsafeMutablePointer<Float>
    private let lock: os_unfair_lock_t
    private var read = 0
    private var count = 0

    init(frames: Int) {
        capacity = frames
        data = .allocate(capacity: frames * 2)
        data.initialize(repeating: 0, count: frames * 2)
        lock = .allocate(capacity: 1)
        lock.initialize(to: os_unfair_lock())
    }

    deinit {
        data.deallocate()
        lock.deallocate()
    }

    func write(left: Float, right: Float) {
        os_unfair_lock_lock(lock)
        if count == capacity { read = (read + 1) % capacity; count -= 1 }
        let w = (read + count) % capacity
        data[w * 2] = left
        data[w * 2 + 1] = right
        count += 1
        os_unfair_lock_unlock(lock)
    }

    func read(into out: UnsafeMutablePointer<Float>, frames: Int, stride: Int, channel: Int, maxLatency: Int) {
        os_unfair_lock_lock(lock)
        if count > maxLatency { let drop = count - maxLatency / 4; read = (read + drop) % capacity; count -= drop }
        let n = min(frames, count)
        for f in 0..<frames {
            if f < n {
                let r = (read + f) % capacity
                out[f * stride + channel] = data[r * 2]
                out[f * stride + channel + 1] = data[r * 2 + 1]
            } else {
                out[f * stride + channel] = 0
                out[f * stride + channel + 1] = 0
            }
        }
        read = (read + n) % capacity
        count -= n
        os_unfair_lock_unlock(lock)
    }
}

struct StereoInput {
    static func each(_ list: UnsafePointer<AudioBufferList>, last: Bool = false, _ body: (Int, Float, Float) -> Void) {
        let buffers = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: list))
        var channels: [(UnsafePointer<Float>, Int)] = []
        var frames = Int.max
        for b in buffers {
            guard let p = b.mData?.assumingMemoryBound(to: Float.self), b.mNumberChannels > 0 else { continue }
            let n = Int(b.mNumberChannels)
            frames = min(frames, Int(b.mDataByteSize) / 4 / n)
            for c in 0..<n { channels.append((UnsafePointer(p + c), n)) }
        }
        guard !channels.isEmpty, frames != .max else { return }
        let i = last ? max(0, channels.count - 2) : 0
        let first = channels[i]
        let second = channels.count > i + 1 ? channels[i + 1] : first
        for f in 0..<frames { body(f, first.0[f * first.1], second.0[f * second.1]) }
    }
}
