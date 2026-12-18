import SwiftUI
import AppKit

// Rendu hors écran de la vue de production avec des données d'exemple.
// Les icônes proviennent uniquement des apps installées, comme dans le menu.
@main
struct RenderUI {
    @MainActor static func draw<V: View>(_ v: V, _ path: String, scale: Double = 2) throws {
        let renderer = ImageRenderer(content:v)
        renderer.scale = scale
        guard let cg = renderer.cgImage,
              let data = NSBitmapImageRep(cgImage:cg).representation(using:.png,properties:[:]) else {
            throw AudioProblem("Rendu indisponible.")
        }
        try data.write(to: URL(fileURLWithPath:path))
    }

    @MainActor static func main() throws {
        let dir = CommandLine.arguments[1]
        if CommandLine.arguments.contains("--icon") {
            try FileManager.default.createDirectory(atPath:dir+"/AppIcon.iconset", withIntermediateDirectories:true)
            for size in [16,32,128,256,512] {
                for scale in [1,2] {
                    let side = CGFloat(size * scale)
                    let logo = Brand().frame(width:side*0.81,height:side*0.81)
                        .shadow(color:.black.opacity(0.20),radius:side*0.022,y:side*0.022)
                        .frame(width:side,height:side)
                    let tag = scale == 1 ? "" : "@2x"
                    try draw(logo,dir+"/AppIcon.iconset/icon_\(size)x\(size)\(tag).png",scale:1)
                }
            }
            return
        }
        let model = Controls()
        model.view = MixerState(output:Output(id:1,uid:"demo",name:"Haut-parleurs du MacBook Pro",rate:48000),loaded:true)
        try draw(Panel(model:model).environment(\.colorScheme,.light),dir+"/Empty.png")
        model.configured = true
        for (i,pair) in [("Brave Browser","app"),("Discord","electron"),("Spotify","AppIcon")].enumerated() {
            let item = Application(id:"test\(i)",name:pair.0,url:nil,owner:0)
            model.view.rows.append(Row(app:item,playing:true))
            model.icons[item.id] = NSImage(contentsOfFile:"/Applications/"+pair.0+".app/Contents/Resources/"+pair.1+".icns")
            var s=Setting()
            s.move(to:[24,80,55][i])
            if i==1 { s.toggle() }
            model.levels[item.id]=s
        }
        for scheme in [ColorScheme.light, ColorScheme.dark] {
            let view = Panel(model:model).environment(\.colorScheme,scheme)
            try draw(view,dir+(scheme == .dark ? "/Dark.png" : "/Light.png"))
            precondition(!model.view.rows.isEmpty)
        }
        model.view.rows[0].error="Lecture interrompue. Vérifie l’accès à l’audio du système."
        try draw(Panel(model:model).environment(\.colorScheme,.light),dir+"/Error.png")
        model.view.problem="Sélectionne une sortie dans les réglages Son du Mac."
        model.configured=false
        try draw(Panel(model:model).environment(\.colorScheme,.dark),dir+"/Issue.png")
    }
}
