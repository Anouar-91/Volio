import SwiftUI
import AppKit

struct Panel: View {
    @ObservedObject var model: Controls
    @Environment(\.colorScheme) var theme
    @State private var confirmReset = false

    private var tint: Color {
        theme == .dark ? Color(red:0.66,green:0.63,blue:1) : Color(red:0.36,green:0.27,blue:0.86)
    }
    private var deviceIcon: String {
        let label = model.view.output?.name.lowercased() ?? ""
        if label.contains("airpods") { return "airpodspro" }
        if ["headphone","casque","beats","écouteur"].contains(where:{ label.contains($0) }) { return "headphones" }
        return "speaker.wave.2"
    }

    var body: some View {
        VStack(spacing:0) {
            HStack(spacing:11) {
                Brand().frame(width:36,height:36)
                VStack(alignment:.leading,spacing:2) {
                    Text(model.options ? "Réglages" : "Volio")
                        .font(.system(size:18, weight:.bold, design:.rounded))
                    HStack(spacing:4) {
                        Image(systemName:deviceIcon).font(.system(size:10.5))
                        Text(model.view.output?.name ?? (model.view.loaded ? "Aucune sortie" : "Connexion au Mac…"))
                            .lineLimit(1).truncationMode(.middle)
                    }
                    .font(.system(size:11.5,weight:.medium)).foregroundStyle(.secondary)
                }
                Spacer(minLength:4)
                Button {
                    if model.options { model.options = false } else { model.showOptions() }
                } label: {
                    Image(systemName:model.options ? "chevron.backward" : "gearshape")
                        .font(.system(size:16,weight:.medium)).frame(width:30,height:30)
                        .contentShape(Circle()).foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(model.options ? "Retour au mixeur" : "Réglages")
                .help(model.options ? "Retour au mixeur" : "Réglages et aide")
            }
            .padding(.horizontal,19).padding(.vertical,16)
            Divider()
            if model.options {
                settings
            } else {
                if let issue = model.view.problem {
                    HStack(alignment:.firstTextBaseline, spacing:6) {
                        Image(systemName:"exclamationmark.triangle.fill").foregroundStyle(.orange)
                        Text(issue).fixedSize(horizontal:false, vertical:true)
                        Spacer(minLength:1)
                        Button("Actualiser") { model.audio.refresh(retry:true) }.foregroundStyle(tint).buttonStyle(.plain)
                    }
                    .font(.system(size:12))
                    .padding(14).background(Color.orange.opacity(0.06))
                }
                if model.view.rows.isEmpty {
                    VStack(spacing:8) {
                        Image(systemName:"waveform").font(.system(size:26,weight:.medium))
                            .foregroundStyle(tint).frame(width:56,height:56).background(tint.opacity(0.09),in:Circle())
                            .padding(.bottom,5)
                        Text(!model.view.loaded ? "Recherche des apps…" : model.view.problem == nil ?
                             "Lance une vidéo ou un morceau" : "En attente du son")
                            .font(.system(size:14,weight:.semibold))
                        Text("Chaque app qui diffuse du son\napparaît ici avec son propre volume.")
                            .foregroundStyle(.secondary).multilineTextAlignment(.center)
                            .font(.system(size:12)).lineSpacing(2)
                    }.padding(.vertical,28)
                } else {
                    let rows = model.view.rows
                    let problems = rows.filter { $0.error != nil }.count
                    if rows.count * 62 + problems * 60 > 385 {
                        ScrollView { faders }.frame(height:365)
                    } else {
                        faders
                    }
                }
                if !model.configured && model.view.problem == nil {
                    HStack(alignment:.firstTextBaseline,spacing:7) {
                        Image(systemName:"info.circle").foregroundStyle(tint)
                        Text("Au premier réglage, autorise l’accès à l’audio du système. Aucun son n’est enregistré.")
                            .font(.system(size:11.5)).foregroundStyle(.secondary)
                            .lineSpacing(1.5).fixedSize(horizontal:false,vertical:true)
                        Spacer(minLength:0)
                    }
                    .padding(10)
                    .background(tint.opacity(0.065),in:RoundedRectangle(cornerRadius:10))
                    .padding(.horizontal,15).padding(.bottom,14)
                }
            }
            Divider()
            HStack(spacing:8) {
                if model.options {
                    Text("Volio 1.0 bêta").foregroundStyle(.secondary)
                } else {
                    Button { model.showOptions() } label: {
                        HStack(spacing:5) {
                            Image(systemName:model.levels.isEmpty ? "questionmark.circle" : "checkmark.circle")
                            Text(model.levels.isEmpty ? "Aide et réglages" : "Volumes mémorisés")
                        }
                        .foregroundStyle(.secondary).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).help("Aide et réglages")
                }
                Spacer()
                Button { NSApplication.shared.terminate(nil) } label: {
                    HStack(spacing:5) {
                        Image(systemName:"power").font(.system(size:11,weight:.medium))
                        Text("Quitter")
                    }.contentShape(Rectangle())
                }
                .keyboardShortcut("q").buttonStyle(.plain).help("Quitter et rétablir les volumes d’origine")
            }
            .font(.system(size:11.5,weight:.medium))
            .padding(.horizontal,20).frame(height:40)
            .background(Color.primary.opacity(0.018))
        }
        .frame(width:358)
        .fixedSize(horizontal:false,vertical:true)
        .tint(tint)
        .background(theme == .dark ? Color(red:0.14, green:0.142, blue:0.17) : Color(red:0.992,green:0.992,blue:1))
    }

    private var faders: some View {
        VStack(spacing:0) {
            ForEach(model.view.rows) { row in
                if row.id != model.view.rows.first?.id {
                    Divider().padding(.leading,68).padding(.trailing,19)
                }
                AppFader(model:model, row:row, tint:tint)
            }
        }
        .padding(.vertical,5)
    }

    private var settings: some View {
        VStack(alignment:.leading, spacing:14) {
            Toggle("Ouvrir Volio à la connexion", isOn:Binding(get:{model.startup},set:{model.setStartup($0)}))
                .toggleStyle(.switch).controlSize(.small).font(.system(size:13,weight:.medium))
            if !model.loginMessage.isEmpty {
                Text(model.loginMessage).font(.caption).foregroundStyle(.secondary)
            }
            Divider()
            detail("slider.horizontal.3", "Volume par app", "Le curseur règle le son de l’app entière, y compris tous les onglets d’un navigateur. Clique sur le haut-parleur pour couper le son ou sur le pourcentage pour revenir à 100 %.")
            detail("lock", "Accès au son", "Autorise Volio dans la rubrique d’enregistrement de l’écran et de l’audio du système. Le son est ajusté en direct sur ce Mac. Volio n’enregistre aucun fichier audio.")
            HStack {
                Button("Ouvrir les réglages macOS") { model.openPrivacy() }
                Spacer(minLength:4)
                Button("Réessayer") {
                    model.audio.refresh(retry:true)
                    model.options = false
                }
            }.controlSize(.small)
            Divider()
            Button("Réinitialiser tous les volumes") { confirmReset = true }
                .disabled(model.levels.isEmpty)
                .alert("Rétablir tous les volumes à 100 % ?", isPresented:$confirmReset) {
                    Button("Annuler",role:.cancel) {}
                    Button("Réinitialiser",role:.destructive) { model.reset() }
                } message: { Text("Les réglages mémorisés seront effacés, y compris ceux des apps fermées.") }
        }
        .padding(20)
    }

    private func detail(_ symbol: String, _ title: String, _ text: String) -> some View {
        HStack(alignment:.firstTextBaseline, spacing:9) {
            Image(systemName:symbol).foregroundStyle(tint).frame(width:16)
            VStack(alignment:.leading,spacing:4) {
                Text(title).font(.system(size:13,weight:.semibold))
                Text(text).font(.system(size:12)).foregroundStyle(.secondary).lineSpacing(1.5)
                    .fixedSize(horizontal:false, vertical:true)
            }
        }
    }
}
