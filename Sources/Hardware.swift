import Foundation
import CoreAudio

typealias OID = AudioObjectID
typealias Scope = AudioObjectPropertyScope
let globalScope = kAudioObjectPropertyScopeGlobal
let inputScope = kAudioObjectPropertyScopeInput
let outputScope = kAudioObjectPropertyScopeOutput

struct AudioProblem: LocalizedError {
    var message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

func check(_ status: OSStatus, _ operation: String) throws {
    guard status != noErr else { return }
    let bytes = withUnsafeBytes(of: status.bigEndian) { Array($0) }
    let code = bytes.allSatisfy { (32...126).contains($0) } ?
        String(decoding: bytes, as: UTF8.self) : "\(status)"
    throw AudioProblem("\(operation) (\(code)).")
}

struct Output: Equatable {
    let id: OID
    let uid: String
    let name: String
    let rate: Double
}

enum HAL {
    static let system = OID(kAudioObjectSystemObject)

    static func address(_ selector: AudioObjectPropertySelector, _ scope: Scope = globalScope) -> AudioObjectPropertyAddress {
        .init(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    static func value<T>(_ object: OID, _ selector: UInt32, _ initial: T, _ scope: Scope = globalScope) -> T? {
        var addr = address(selector, scope)
        var v = initial
        var size = UInt32(MemoryLayout<T>.size)
        let result = withUnsafeMutableBytes(of: &v) { bytes in
            AudioObjectGetPropertyData(object, &addr, 0, nil, &size, bytes.baseAddress!)
        }
        guard result == noErr, size == MemoryLayout<T>.size else { return nil }
        return v
    }

    static func string(_ object: OID, _ selector: UInt32) -> String? {
        var addr = address(selector)
        var cf: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout.size(ofValue: cf))
        guard AudioObjectGetPropertyData(object, &addr, 0, nil, &size, &cf) == noErr else { return nil }
        return cf?.takeRetainedValue() as String?
    }

    static func ids(_ object: OID, _ selector: UInt32, _ scope: Scope = globalScope) -> [OID]? {
        var addr = address(selector, scope)
        let width = UInt32(MemoryLayout<OID>.size)
        // Les processus peuvent démarrer ou se fermer entre les deux lectures.
        for _ in 0..<2 {
            var n: UInt32 = 0
            guard AudioObjectGetPropertyDataSize(object, &addr, 0, nil, &n) == noErr,
                  n % width == 0, n <= 1_048_576 else { return nil }
            if n == 0 { return [] }
            var buffer = [OID](repeating: 0, count: Int(n / width))
            let status = buffer.withUnsafeMutableBytes {
                AudioObjectGetPropertyData(object, &addr, 0, nil, &n, $0.baseAddress!)
            }
            if status == noErr { return Array(buffer.prefix(Int(n / width))) }
        }
        return nil
    }

    static func output() -> Output? {
        guard let id = value(system, kAudioHardwarePropertyDefaultOutputDevice, OID(0)), id != 0,
              let uid = string(id, kAudioDevicePropertyDeviceUID), !uid.isEmpty,
              let rate = value(id, kAudioDevicePropertyNominalSampleRate, Double(0)),
              rate.isFinite && rate > 0 else { return nil }
        return Output(id: id, uid: uid, name: string(id, kAudioObjectPropertyName) ?? "Sortie du Mac", rate: rate)
    }

    static func configuration(_ device: OID, _ scope: Scope) -> [Int]? {
        var addr = address(kAudioDevicePropertyStreamConfiguration, scope)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(device, &addr, 0, nil, &size) == noErr else { return nil }
        if size == 0 { return [] }
        guard size <= 1_048_576 else { return nil }
        let memory = UnsafeMutableRawPointer.allocate(byteCount: max(Int(size),MemoryLayout<AudioBufferList>.size),
                                                      alignment: MemoryLayout<AudioBufferList>.alignment)
        defer { memory.deallocate() }
        guard AudioObjectGetPropertyData(device, &addr, 0, nil, &size, memory) == noErr,
              size >= MemoryLayout<UInt32>.size else { return nil }
        let abl = memory.assumingMemoryBound(to: AudioBufferList.self)
        guard Int(abl.pointee.mNumberBuffers) <= Int(size) / MemoryLayout<AudioBuffer>.stride else { return nil }
        return UnsafeMutableAudioBufferListPointer(abl).map { Int($0.mNumberChannels) }
    }

    static func floatStream(_ stream: OID) -> Bool {
        guard let f = value(stream, kAudioStreamPropertyVirtualFormat, AudioStreamBasicDescription()) else { return false }
        return f.mFormatID == kAudioFormatLinearPCM && f.mBitsPerChannel == 32 &&
               (f.mFormatFlags & kAudioFormatFlagIsFloat) != 0 &&
               (f.mFormatFlags & kAudioFormatFlagIsBigEndian) == 0
    }

    static func checkedLayout(_ device: OID, physical: [Int]) -> Int? {
        guard let inputs = configuration(device, inputScope),
              let outputs = configuration(device, outputScope),
              inputs.starts(with: physical), let first = outputs.first, first > 0 else { return nil }
        let tap = Array(inputs.dropFirst(physical.count))
        guard tap == [2] || tap == [1,1],
              let inStreams = ids(device, kAudioDevicePropertyStreams, inputScope),
              let outStreams = ids(device, kAudioDevicePropertyStreams, outputScope),
              inStreams.count == inputs.count, outputs.count == outStreams.count,
              inStreams.suffix(tap.count).allSatisfy(floatStream),
              outStreams.prefix(first == 1 ? 2 : 1).allSatisfy(floatStream) else { return nil }
        return tap.count
    }
}

struct Link: Equatable {
    let processes: [OID]
    let output: Output
}

// Une route privée par application atténuée. Tout est créé et détruit sur une
// file série, y compris si une étape intermédiaire échoue.
final class Route {
    let link: Link
    private var tap: OID = 0
    private var device: OID = 0
    private var render: OpaquePointer?
    private var lastFrames: UInt64 = 0
    private var lastGood: TimeInterval = 0

    init(link: Link, gain: Int) throws {
        self.link = link
        do {
            try open(level: gain)
        } catch {
            close()
            throw error
        }
    }

    private func open(level: Int) throws {
        guard !link.processes.isEmpty, !link.processes.contains(0) else { throw AudioProblem("Aucun flux audio.") }
        let output = link.output
        let config = CATapDescription(stereoMixdownOfProcesses: link.processes)
        config.uuid = UUID()
        config.name = "Volio"
        config.isPrivate = true
        config.muteBehavior = .mutedWhenTapped
        try check(AudioHardwareCreateProcessTap(config, &tap), "Accès au son refusé ou indisponible")
        guard tap != 0, let tapUID = HAL.string(tap, kAudioTapPropertyUID), !tapUID.isEmpty else {
            throw AudioProblem("Flux audio introuvable.")
        }

        let properties: [String: Any] = [
            kAudioAggregateDeviceUIDKey: "fr.volio.route." + UUID().uuidString,
            kAudioAggregateDeviceNameKey: "Volio",
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceMainSubDeviceKey: output.uid,
            kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: output.uid]],
            kAudioAggregateDeviceTapAutoStartKey: false,
            kAudioAggregateDeviceTapListKey: [[kAudioSubTapUIDKey: tapUID, kAudioSubTapDriftCompensationKey: true] as [String: Any]]
        ]
        try check(AudioHardwareCreateAggregateDevice(properties as CFDictionary, &device), "Sortie indisponible")
        guard device != 0 else { throw AudioProblem("Aucune sortie disponible.") }
        var shape: (Int, Int)?
        for delay in [0.0, 0.02, 0.04, 0.08, 0.16] {
            if delay > 0 { Thread.sleep(forTimeInterval: delay) }
            if let original = HAL.configuration(output.id, inputScope),
               let taps = HAL.checkedLayout(device, physical: original) {
                shape = (original.count, taps)
                break
            }
        }
        guard let (skip, count) = shape,
              let context = vo_create(Int32(level), output.rate, UInt32(skip), UInt32(count)) else {
            throw AudioProblem("Format incompatible. Essaie les haut-parleurs du Mac ou un casque stéréo.")
        }
        render = context
        try check(vo_attach(context, device), "Lecture audio impossible")
        lastGood = ProcessInfo.processInfo.systemUptime
    }

    func set(_ value: Int) {
        if let render { vo_gain(render, Int32(value)) }
    }

    // Un périphérique débranché ou un changement de format peut stopper les callbacks.
    func healthy(at now: TimeInterval) -> Bool {
        guard let render else { return false }
        let frames = vo_cycles(render)
        if frames != lastFrames, vo_errors(render) < 15 { lastGood = now }
        lastFrames = frames
        return now - lastGood < 3.5
    }

    func close() {
        if let render { vo_release(render) }
        render = nil
        if device != 0 { AudioHardwareDestroyAggregateDevice(device); device = 0 }
        if tap != 0 { AudioHardwareDestroyProcessTap(tap); tap = 0 }
    }
    deinit { close() }
}
