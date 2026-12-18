import Foundation
import CoreAudio

protocol AudioChannel: AnyObject {
    var link: Link { get }
    func set(_ value: Int)
    func close()
    func healthy(at now: TimeInterval) -> Bool
}
extension Route: AudioChannel {}

struct Row: Identifiable, Equatable {
    let app: Application
    let playing: Bool
    var error: String?
    var id: String { app.id }
}
struct MixerState: Equatable {
    var output: Output?
    var rows: [Row] = []
    var problem: String?
    var loaded = false
}

final class Patchbay {
    private var routes: [String: AudioChannel] = [:]
    private var failures: [String: (link: Link, detail: String)] = [:]
    private var lastActive: [String: TimeInterval] = [:]
    var make: (Link, Int) throws -> AudioChannel = { try Route(link: $0, gain: $1) }

    func close(_ key: String) { routes.removeValue(forKey: key)?.close() }
    func stop() {
        for route in routes.values { route.close() }
        routes.removeAll()
        lastActive.removeAll()
        failures.removeAll()
    }
    func retry() { failures.removeAll() }

    // Différencier une pause brève d'une fermeture évite de rouvrir le flux
    // entre deux pistes. Un changement de sortie impose une fermeture immédiate.
    func sync(_ entries: [String: Playback], _ output: Output?, _ amounts: [String: Setting],
              now: TimeInterval, ids: Set<OID>) -> [Row] {
        for (key, channel) in routes {
            let recent = now - (lastActive[key] ?? 0) < 3
            if (amounts[key]?.gain ?? 100) == 100 || channel.link.output != output ||
                entries[key] == nil || entries[key]?.outside == true ||
                !Set(channel.link.processes).isSubset(of: ids) ||
                (!recent && entries[key]?.playing != true) {
                close(key)
            }
        }
        failures = failures.filter { (amounts[$0.key]?.gain ?? 100) < 100 && entries[$0.key] != nil }
        lastActive = lastActive.filter { entries[$0.key] != nil }
        var rows: [Row] = []
        for (key, item) in entries {
            let gain = amounts[key]?.gain ?? 100
            var row = Row(app: item.app, playing: item.playing)
            defer { rows.append(row) }
            if item.outside {
                row.error = "Choisis la sortie par défaut du Mac dans cette app."
                continue
            }
            guard let output, gain < 100 else { continue }
            if !item.playing {
                routes[key]?.set(gain)
                continue
            }
            lastActive[key] = now
            let link = Link(processes: item.processes, output: output)
            if let route = routes[key], route.link != link { close(key) }
            if let route = routes[key] {
                if route.healthy(at: now) {
                    route.set(gain)
                } else {
                    close(key)
                    failures[key] = (link, "Lecture interrompue. Vérifie l’accès à l’audio du système.")
                }
            } else if failures[key]?.link != link {
                failures.removeValue(forKey: key)
                do {
                    routes[key] = try make(link, gain)
                } catch {
                    failures[key] = (link, error.localizedDescription)
                }
            }
            row.error = failures[key]?.detail
        }
        return rows.sorted { a,b in
            let order = a.app.name.localizedCaseInsensitiveCompare(b.app.name)
            return order == .orderedSame ? a.id < b.id : order == .orderedAscending
        }
    }
}

final class Mixer {
    private let queue = DispatchQueue(label: "fr.volio.audio.control", qos: .userInitiated)
    private let inventory = Inventory()
    private let patchbay = Patchbay()
    private var requests: [String: Setting] = [:]
    private var latest = MixerState()
    private var entries: [String: Playback] = [:]
    private var ids: Set<OID> = []
    private var output: Output?
    private var problem: String?
    private var timer: DispatchSourceTimer?
    private var pending: DispatchWorkItem?
    private var sleeping = false
    private var stopped = false
    private var receive: ((MixerState) -> Void)?
    private struct Watch: Hashable { let id: OID; let selector: UInt32 }
    private var watches = Set<Watch>()
    private lazy var listener: AudioObjectPropertyListenerBlock = { [weak self] _,_ in self?.soon() }

    func start(_ settings: [String: Setting], publish: @escaping (MixerState) -> Void) {
        queue.async {
            self.receive = publish
            self.requests = settings
            let clock = DispatchSource.makeTimerSource(queue: self.queue)
            clock.schedule(deadline: .now()+2, repeating: 2, leeway: .milliseconds(200))
            clock.setEventHandler { [weak self] in self?.scan() }
            self.timer = clock
            clock.resume()
            self.scan()
        }
    }

    private func soon() {
        guard pending == nil, !sleeping, !stopped else { return }
        let work = DispatchWorkItem { [weak self] in
            self?.pending = nil
            self?.scan()
        }
        pending = work
        queue.asyncAfter(deadline: .now()+0.045, execute: work)
    }

    private func observe(_ desired: Set<Watch>) {
        for watch in watches.subtracting(desired) {
            var a = HAL.address(watch.selector)
            AudioObjectRemovePropertyListenerBlock(watch.id, &a, queue, listener)
            watches.remove(watch)
        }
        for watch in desired.subtracting(watches) {
            var a = HAL.address(watch.selector)
            if AudioObjectAddPropertyListenerBlock(watch.id, &a, queue, listener) == noErr {
                watches.insert(watch)
            }
        }
    }

    private func scan() {
        guard !sleeping && !stopped else { return }
        let system = HAL.system
        let all = HAL.ids(system, kAudioHardwarePropertyProcessObjectList)
        let valid = all ?? []
        let target = HAL.output()
        var updates: Set<Watch> = [
            Watch(id: system, selector: kAudioHardwarePropertyProcessObjectList),
            Watch(id: system, selector: kAudioHardwarePropertyDefaultOutputDevice)
        ]
        if let target { updates.insert(Watch(id: target.id, selector: kAudioDevicePropertyNominalSampleRate)) }
        for id in valid { updates.insert(Watch(id: id, selector: kAudioProcessPropertyIsRunningOutput)) }
        observe(updates)
        output = target
        ids = Set(valid)
        problem = nil
        if all == nil { problem = "La liste des apps audio est indisponible." }
        if target == nil { problem = "Sélectionne une sortie dans les réglages Son du Mac." }
        entries = inventory.scan(ids: valid, output: target, saved: Set(requests.keys),
                                 now: ProcessInfo.processInfo.systemUptime)
        apply()
    }

    private func apply() {
        guard !sleeping && !stopped else { return }
        let rows = patchbay.sync(entries, output, requests, now: ProcessInfo.processInfo.systemUptime, ids: ids)
        let state = MixerState(output: output, rows: rows, problem: problem, loaded: true)
        guard latest != state, let publish = receive else { return }
        latest = state
        DispatchQueue.main.async { publish(state) }
    }

    func update(_ settings: [String: Setting]) {
        queue.async {
            self.requests = settings
            self.apply()
        }
    }
    func refresh(retry: Bool = false) {
        queue.async {
            if retry { self.patchbay.retry() }
            self.scan()
        }
    }
    func sleep(_ value: Bool) {
        queue.async {
            self.sleeping = value
            if value { self.patchbay.stop() } else { self.scan() }
        }
    }
    func shutdown(_ done: @escaping () -> Void) {
        queue.async {
            self.stopped = true
            self.pending?.cancel()
            self.timer?.cancel()
            self.observe([])
            self.patchbay.stop()
            DispatchQueue.main.async { done() }
        }
    }
}
