import AudioToolbox
import CoreAudio
import DeskCore
import Foundation

struct AudioInput: Identifiable, Equatable {
    let id: String
    let deviceID: AudioDeviceID
    let name: String
    let isContinuity: Bool
}

enum AudioInputs {
    static func available() -> [AudioInput] {
        let system = AudioObjectID(kAudioObjectSystemObject)
        var address = address(kAudioHardwarePropertyDevices)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr,
              size >= MemoryLayout<AudioDeviceID>.stride else { return [] }

        var ids = [AudioDeviceID](repeating: kAudioObjectUnknown, count: Int(size) / MemoryLayout<AudioDeviceID>.stride)
        let status = ids.withUnsafeMutableBytes {
            AudioObjectGetPropertyData(system, &address, 0, nil, &size, $0.baseAddress!)
        }
        guard status == noErr else { return [] }

        return ids.prefix(Int(size) / MemoryLayout<AudioDeviceID>.stride).compactMap { id in
            guard hasInput(id),
                  let uid = string(kAudioDevicePropertyDeviceUID, of: id),
                  let name = string(kAudioObjectPropertyName, of: id) else { return nil }
            let transport = number(kAudioDevicePropertyTransportType, of: id)
            let isContinuity = transport == kAudioDeviceTransportTypeContinuityCaptureWired
                || transport == kAudioDeviceTransportTypeContinuityCaptureWireless
            return AudioInput(id: uid, deviceID: id, name: name, isContinuity: isContinuity)
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    static func configure(_ unit: AudioUnit, for input: AudioInput) throws {
        var device = input.deviceID
        let status = AudioUnitSetProperty(unit, kAudioOutputUnitProperty_CurrentDevice,
                                          kAudioUnitScope_Global, 0, &device, UInt32(MemoryLayout<AudioDeviceID>.size))
        guard status == noErr else {
            throw DeskError.message("無法使用「\(input.name)」收音。請確認裝置已連接，再試一次。")
        }
        try verify(unit, for: input)
    }

    static func resolve(_ uid: String?) throws -> AudioInput? {
        guard let uid else { return nil }
        guard let device = available().first(where: { $0.id == uid }) else {
            throw DeskError.message("找不到選取的麥克風。請重新連接，或從「音訊輸入」選擇其他裝置。")
        }
        return device
    }

    static func verify(_ unit: AudioUnit, for input: AudioInput) throws {
        var device = AudioDeviceID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        let status = AudioUnitGetProperty(unit, kAudioOutputUnitProperty_CurrentDevice,
                                          kAudioUnitScope_Global, 0, &device, &size)
        guard status == noErr, device == input.deviceID else {
            throw DeskError.message("無法確認「\(input.name)」是目前的收音裝置。請重新連接後再試。")
        }
    }

    private static func address(_ selector: AudioObjectPropertySelector,
                                scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    private static func hasInput(_ id: AudioDeviceID) -> Bool {
        var address = address(kAudioDevicePropertyStreamConfiguration, scope: kAudioObjectPropertyScopeInput)
        var size: UInt32 = 0
        guard number(kAudioDevicePropertyDeviceIsAlive, of: id) == 1,
              AudioObjectGetPropertyDataSize(id, &address, 0, nil, &size) == noErr,
              size >= MemoryLayout<AudioBufferList>.size else { return false }
        let raw = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: MemoryLayout<AudioBufferList>.alignment)
        defer { raw.deallocate() }
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, raw) == noErr else { return false }
        let buffers = UnsafeMutableAudioBufferListPointer(raw.bindMemory(to: AudioBufferList.self, capacity: 1))
        return buffers.contains { $0.mNumberChannels > 0 }
    }

    private static func string(_ selector: AudioObjectPropertySelector, of id: AudioDeviceID) -> String? {
        var address = address(selector)
        var result: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout.size(ofValue: result))
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, &result) == noErr else { return nil }
        return result?.takeRetainedValue() as String?
    }

    private static func number(_ selector: AudioObjectPropertySelector, of id: AudioDeviceID) -> UInt32? {
        var address = address(selector)
        var result: UInt32 = 0
        var size = UInt32(MemoryLayout.size(ofValue: result))
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, &result) == noErr else { return nil }
        return result
    }
}
