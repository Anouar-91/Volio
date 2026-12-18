import AppKit
import CoreAudio

struct Setting: Codable, Equatable {
    private(set) var volume = 100
    private(set) var muted = false
    private var previous = 100
    var gain: Int { muted ? 0 : min(100, max(0, volume)) }

    mutating func move(to value: Int) {
        let clamped = min(100, max(0, value))
        if clamped == 0 && volume > 0 { previous = volume }
        volume = clamped
        muted = false
    }

    mutating func toggle() {
        if volume == 0 { move(to: previous > 0 ? previous : 100) }
        else { muted.toggle() }
    }
}

struct Application: Equatable, Identifiable {
    let id: String
    let name: String
    let url: URL?
    let owner: pid_t
}

struct Playback: Equatable {
    var app: Application
    var processes: [OID] = []
    var outside = false
    var playing: Bool { !processes.isEmpty || outside }
}

enum AppLookup {
    static func outerBundle(_ path: String) -> URL? {
        var prefix = ""
        for part in path.split(separator: "/") {
            prefix += "/" + part
            if part.hasSuffix(".app") { return URL(fileURLWithPath: prefix, isDirectory: true) }
        }
        return nil
    }

    static func canonicalBundle(_ raw: String) -> String {
        if let range = raw.range(of: ".helper", options: [.caseInsensitive]),
           range.upperBound == raw.endIndex || raw[range.upperBound] == "." {
            return String(raw[..<range.lowerBound])
        }
        return raw
    }

    private static func desktopApp(_ item: NSRunningApplication) -> Application? {
        guard let id = item.bundleIdentifier, let url = item.bundleURL,
              !id.isEmpty, id != Bundle.main.bundleIdentifier,
              item.activationPolicy == .regular, !item.isTerminated else { return nil }
        return Application(id: id, name: item.localizedName ?? url.deletingPathExtension().lastPathComponent,
                           url: url, owner: item.processIdentifier)
    }

    static func resolve(_ pid: pid_t, audioID: String) -> Application? {
        guard pid > 1, pid != getpid(), audioID != Bundle.main.bundleIdentifier,
              !["com.apple.audio.coreaudiod", "com.apple.Core-Audio-Driver-Service",
                "com.apple.controlcenter","com.apple.systemuiserver","com.apple.notificationcenterui",
                "com.apple.audio.DriverHelper","com.apple.Siri","com.apple.WindowServer",
                "com.apple.audio.AudioComponentRegistrar","com.apple.audio.SystemSoundServer",
                "com.apple.assistantd","com.apple.accessibility.axassetsd",
                "com.bearisdriving.BGM.App"].contains(audioID) else { return nil }
        let proc = NSRunningApplication(processIdentifier: pid)
        if let proc, let app = desktopApp(proc), !app.id.contains(".helper") { return app }

        var path = [CChar](repeating: 0, count: 4096)
        let executable = vo_path(pid, &path, UInt32(path.count)) > 0 ?
            String(cString: path) : proc?.executableURL?.path ?? ""
        let outer = outerBundle(executable)
        let root = outer.flatMap { Bundle(url: $0) }
        let original = audioID.isEmpty ? (proc?.bundleIdentifier ?? "") : audioID
        let key = canonicalBundle(root?.bundleIdentifier ?? original)
        guard key != Bundle.main.bundleIdentifier else { return nil }
        if !key.isEmpty {
            let peers = NSRunningApplication.runningApplications(withBundleIdentifier: key)
            if let app = peers.compactMap(desktopApp).first { return app }
        }
        if let outer, !outer.path.hasPrefix("/System/Library/"), !key.isEmpty {
            let title = root?.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String ??
                        root?.object(forInfoDictionaryKey: "CFBundleName") as? String ??
                        outer.deletingPathExtension().lastPathComponent
            return Application(id: key, name: title, url: outer, owner: pid)
        }
        // Un service audio Chromium ou WebKit peut vivre en dehors du bundle de sa fenêtre.
        var parent = vo_parent(pid)
        for _ in 0..<4 {
            guard parent > 1, parent != pid else { break }
            if let p = NSRunningApplication(processIdentifier: parent),
               let app = desktopApp(p) { return app }
            parent = vo_parent(parent)
        }
        if key.hasPrefix("com.apple.WebKit.") {
            return Application(id: "fr.volio.group.webkit", name: "WebKit", url: nil, owner: pid)
        }
        guard !key.isEmpty, !key.hasPrefix("com.apple."), !executable.hasPrefix("/System/"),
              !key.hasPrefix("com.bearisdriving.BGM") else { return nil }
        let name = proc?.localizedName ?? key.split(separator: ".").last.map(String.init) ?? key
        return Application(id: key, name: name, url: proc?.bundleURL, owner: pid)
    }
}

final class Inventory {
    private struct Cached {
        let pid: pid_t
        let app: Application?
    }
    private var known: [OID: Cached] = [:]
    private var recent: [String: (app: Application, time: TimeInterval)] = [:]

    func scan(ids: [OID], output: Output?, saved: Set<String>, now: TimeInterval) -> [String: Playback] {
        let valid = Set(ids)
        known = known.filter { valid.contains($0.key) }
        var result: [String: Playback] = [:]
        for id in ids.sorted() {
            guard HAL.value(id, kAudioProcessPropertyIsRunningOutput, UInt32(0)) == 1,
                  let pid = HAL.value(id, kAudioProcessPropertyPID, pid_t(0)), pid > 1, pid != getpid() else { continue }
            if known[id]?.pid != pid {
                let bundle = HAL.string(id, kAudioProcessPropertyBundleID) ?? ""
                known[id] = Cached(pid: pid, app: AppLookup.resolve(pid, audioID: bundle))
            }
            guard let app = known[id]?.app else { continue }
            let destinations = HAL.ids(id, kAudioProcessPropertyDevices, outputScope) ?? []
            var item = result[app.id] ?? Playback(app: app)
            if let output, !destinations.isEmpty && !destinations.contains(output.id) {
                item.outside = true
            } else {
                item.processes.append(id)
            }
            recent[app.id] = (app, now)
            result[app.id] = item
        }
        for (id, prior) in recent where result[id] == nil {
            if (saved.contains(id) || now - prior.time < 25),
               let app = NSRunningApplication(processIdentifier: prior.app.owner), !app.isTerminated {
                result[id] = Playback(app: prior.app)
            } else {
                recent.removeValue(forKey: id)
            }
        }
        return result
    }
}
