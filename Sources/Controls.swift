import AppKit
import SwiftUI
import ServiceManagement

enum LocalLevels {
    static let key = "volio.mix.1"
    static func read(from prefs: UserDefaults = .standard) -> [String: Setting] {
        guard let data = prefs.data(forKey: key),
              let all = try? JSONDecoder().decode([String: Setting].self, from: data) else { return [:] }
        return all.filter { !$0.key.isEmpty && (0...100).contains($0.value.volume) && $0.value.gain < 100 }
    }
    static func save(_ all: [String: Setting], to prefs: UserDefaults = .standard) {
        if all.isEmpty { prefs.removeObject(forKey: key) }
        else if let data = try? JSONEncoder().encode(all) { prefs.set(data, forKey: key) }
    }
}

@MainActor
final class Controls: ObservableObject {
    @Published var view = MixerState()
    @Published var levels: [String: Setting] = [:]
    @Published var icons: [String: NSImage] = [:]
    @Published var configured = false
    @Published var options = false
    @Published var startup = false
    @Published var loginMessage = ""
    var adjusted: (() -> Void)?
    let audio = Mixer()

    func start() {
        levels = LocalLevels.read()
        configured = UserDefaults.standard.bool(forKey: "volio.used") || !levels.isEmpty
        audio.start(levels) { [weak self] fresh in
            guard let self else { return }
            let keep = Set(fresh.rows.map(\.id))
            var cache = self.icons.filter { keep.contains($0.key) }
            for row in fresh.rows where cache[row.id] == nil {
                if let path = row.app.url?.path {
                    cache[row.id] = NSWorkspace.shared.icon(forFile: path)
                }
            }
            self.icons = cache
            self.view = fresh
            self.adjusted?()
        }
    }

    func apply(_ key: String, _ edit: (inout Setting) -> Void) {
        var item = levels[key] ?? Setting()
        edit(&item)
        if item == (levels[key] ?? Setting()) { return }
        if !configured {
            configured = true
            UserDefaults.standard.set(true, forKey: "volio.used")
        }
        levels[key] = item.gain < 100 ? item : nil
        audio.update(levels)
        LocalLevels.save(levels)
        adjusted?()
    }

    func reset() {
        levels = [:]
        audio.update(levels)
        LocalLevels.save(levels)
        options = false
        adjusted?()
    }

    func openPrivacy() {
        if let page = URL(string:"x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(page)
        }
    }

    func showOptions() {
        startup = SMAppService.mainApp.status == .enabled
        loginMessage = ""
        options = true
    }

    func setStartup(_ value: Bool) {
        let service = SMAppService.mainApp
        do {
            if value { try service.register() } else { try service.unregister() }
            loginMessage = service.status == .requiresApproval ? "Autorise Volio dans les éléments d’ouverture de macOS." : ""
        } catch {
            loginMessage = "Place Volio dans Applications puis vérifie les éléments d’ouverture de macOS."
        }
        startup = service.status == .enabled
    }
}

struct Brand: View {
    var body: some View {
        GeometryReader { geo in
            let side = min(geo.size.width,geo.size.height)
            ZStack {
                RoundedRectangle(cornerRadius: side * 0.275, style: .continuous)
                    .fill(LinearGradient(colors: [Color(red:0.51,green:0.56,blue:1), Color(red:0.36,green:0.25,blue:0.95),
                                                  Color(red:0.23,green:0.13,blue:0.68)],
                                         startPoint: .topLeading, endPoint: .bottomTrailing))
                    .overlay(RoundedRectangle(cornerRadius: side * 0.275, style: .continuous).strokeBorder(.white.opacity(0.20), lineWidth: side * 0.012))
                ForEach(0..<3, id:\.self) { i in
                    let center = side * [0.61,0.35,0.53][i]
                    let x = side * [0.285,0.50,0.715][i]
                    Capsule().fill(.white.opacity(0.45)).frame(width: side*0.055, height: side*0.57)
                        .position(x:x, y:side*0.5)
                    Capsule().fill(.white).frame(width: side*0.055, height: side*0.785-center)
                        .position(x:x, y:(side*0.785+center)/2)
                    Circle().fill(.white).frame(width:side*0.164, height:side*0.164)
                        .shadow(color: .indigo.opacity(0.35), radius:side*0.02,y:side*0.012)
                        .position(x:x, y:center)
                }
            }
        }
        .accessibilityHidden(true)
    }
}

struct LevelBar: View {
    let name: String
    let amount: Int
    let muted: Bool
    var tint: Color
    var change: (Int) -> Void
    @FocusState private var focused: Bool
    @State private var dragging = false

    var body: some View {
        GeometryReader { g in
            let width = max(g.size.width - 14, 1)
            let x = width * CGFloat(amount) / 100
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.115)).frame(height: 5)
                Capsule().fill(muted ? Color.secondary.opacity(0.5) : tint)
                    .frame(width: max(0,x+7), height: 5)
                Circle().fill(Color.white)
                    .overlay(Circle().strokeBorder(.black.opacity(0.12), lineWidth: 0.6))
                    .shadow(color:.black.opacity(0.22), radius: 1.4,y: 0.6)
                    .frame(width:14,height:14).scaleEffect(dragging ? 1.10 : 1)
                    .offset(x:x)
            }
            .frame(width:g.size.width,height:g.size.height,alignment:.leading)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance:0, coordinateSpace:.local)
                .onChanged { d in
                    dragging = true
                    let ratio = min(1,max(0,(d.location.x-7)/width))
                    change(Int((ratio * 100).rounded()))
                }.onEnded { _ in dragging = false })
        }
        .frame(height:22)
        .focusable()
        .focused($focused)
        .onKeyPress(.leftArrow) { change(amount-1); return .handled }
        .onKeyPress(.rightArrow) { change(amount+1); return .handled }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Volume de \(name)")
        .accessibilityValue(muted ? "Muet" : "\(amount) pour cent")
        .accessibilityAdjustableAction { direction in
            if direction == .increment { change(amount+5) }
            if direction == .decrement { change(amount-5) }
        }
    }
}

struct AppFader: View {
    @ObservedObject var model: Controls
    let row: Row
    let tint: Color
    var body: some View {
        let s = model.levels[row.id] ?? Setting()
        let quiet = s.gain == 0
        VStack(alignment:.leading,spacing:4) {
            HStack(spacing:12) {
                if let icon = model.icons[row.id] {
                    Image(nsImage:icon).resizable().interpolation(.high).frame(width:38,height:38)
                        .accessibilityHidden(true)
                } else {
                    Image(systemName: row.id == "fr.volio.group.webkit" ? "globe" : "waveform")
                        .font(.system(size:18, weight:.medium)).foregroundStyle(tint)
                        .frame(width:36,height:36).background(tint.opacity(0.10), in:RoundedRectangle(cornerRadius:9))
                        .frame(width:38)
                }
                VStack(spacing:1) {
                    HStack(spacing:6) {
                        Text(row.app.name).lineLimit(1).font(.system(size:13, weight:.semibold))
                        if !row.playing {
                            Image(systemName:"pause.fill").font(.system(size:9)).foregroundStyle(.secondary)
                                .help("En pause").accessibilityLabel("En pause")
                        }
                        Spacer(minLength:2)
                        Button {
                            model.apply(row.id) { $0.move(to:100) }
                        } label: {
                            Text("\(s.volume) %").monospacedDigit().font(.system(size:12,weight:.medium))
                                .foregroundStyle(quiet || s.volume == 100 ? Color.secondary : tint)
                        }
                        .buttonStyle(.plain)
                        .help("Rétablir le son à 100 %")
                        .accessibilityLabel("Rétablir \(row.app.name) à 100 %")
                    }
                    LevelBar(name:row.app.name, amount:s.volume, muted:quiet, tint:tint) { amount in
                        model.apply(row.id) { $0.move(to:amount) }
                    }
                }
                Button {
                    model.apply(row.id) { $0.toggle() }
                } label: {
                    Image(systemName: quiet ? "speaker.slash.fill" : s.volume < 34 ? "speaker.wave.1.fill" :
                          s.volume < 67 ? "speaker.wave.2.fill" : "speaker.wave.3.fill")
                        .font(.system(size:14,weight:.medium)).foregroundStyle(quiet ? Color.red : Color.primary.opacity(0.75))
                        .frame(width:32,height:32).background(quiet ? Color.red.opacity(0.115) : Color.primary.opacity(0.055),in:Circle())
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .help(quiet ? "Réactiver le son" : "Couper le son")
                .accessibilityLabel((quiet ? "Réactiver le son de " : "Couper le son de ") + row.app.name)
            }
            if let error = row.error {
                HStack(alignment:.firstTextBaseline, spacing:5) {
                    Image(systemName:"exclamationmark.triangle.fill").foregroundStyle(.orange)
                    Text(verbatim:error).foregroundStyle(.secondary)
                        .frame(maxWidth:.infinity,alignment:.leading).fixedSize(horizontal:false, vertical:true)
                    Button("Réessayer") { model.audio.refresh(retry:true) }.buttonStyle(.plain).foregroundStyle(tint).fixedSize()
                }.font(.system(size:11)).padding(.leading,4)
            }
        }
        .padding(.horizontal,18)
        .padding(.vertical,11)
    }
}
