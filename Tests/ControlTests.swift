import Foundation
import CoreAudio

private final class FakeChannel: AudioChannel {
    let link: Link
    var gain: Int
    var closed = false
    var working = true
    init(_ link:Link, _ gain:Int) { self.link = link; self.gain = gain }
    func set(_ value:Int) { gain = value }
    func healthy(at now:TimeInterval) -> Bool { working }
    func close() { closed = true }
}

private final class MemoryStore: UserDefaults, @unchecked Sendable {
    var values: [String:Any] = [:]
    override func data(forKey key:String) -> Data? { values[key] as? Data }
    override func set(_ value:Any?,forKey key:String) { values[key] = value }
    override func removeObject(forKey key:String) { values.removeValue(forKey:key) }
}

@main
struct ControlTests {
    static func main() throws {
        let path = "/Applications/Brave Browser.app/Contents/Frameworks/Brave Browser Framework.framework/Helpers/Brave Browser Helper.app/Contents/MacOS/Brave Browser Helper"
        precondition(AppLookup.outerBundle(path)?.path == "/Applications/Brave Browser.app")
        precondition(AppLookup.canonicalBundle("com.brave.Browser.helper.renderer") == "com.brave.Browser")
        precondition(AppLookup.canonicalBundle("com.sample.helpers") == "com.sample.helpers")
        precondition(AppLookup.outerBundle("/usr/bin/afplay") == nil)
        print("OK • Regroupement des processus de navigateur.")

        var a = Setting()
        precondition(a.gain == 100)
        a.move(to:23)
        a.toggle()
        precondition(a.muted && a.gain==0 && a.volume==23)
        a.toggle()
        precondition(a.gain==23)
        a.move(to:0)
        a.toggle()
        precondition(a.gain==23)
        a.move(to:500)
        precondition(a.gain==100)
        a.move(to:-5)
        precondition(a.gain==0)
        a.move(to:42)
        var b = Setting()
        b.move(to:70)
        b.toggle()
        let store = MemoryStore()
        LocalLevels.save(["one":a,"two":b,"ignore":Setting()],to:store)
        let saved = LocalLevels.read(from:store)
        precondition(saved == ["one":a,"two":b])
        LocalLevels.save([:],to:store)
        precondition(LocalLevels.read(from:store).isEmpty)
        store.set(Data([0xff]),forKey:LocalLevels.key)
        precondition(LocalLevels.read(from:store).isEmpty)
        print("OK • Muet réversible, bornes du curseur, sauvegarde et restauration.")

        let app1 = Application(id:"one",name:"Brave",url:nil,owner:11)
        let app2 = Application(id:"two",name:"Spotify",url:nil,owner:22)
        let speakers = Output(id:1,uid:"mac",name:"Mac",rate:48_000)
        let headphones = Output(id:2,uid:"buds",name:"Écouteurs",rate:44_100)
        var live = ["one":Playback(app:app1,processes:[3,4]),"two":Playback(app:app2,processes:[9])]
        let mixer = Patchbay()
        var channels: [FakeChannel] = []
        mixer.make = { route,gain in
            let fake = FakeChannel(route,gain)
            channels.append(fake)
            return fake
        }
        var settings: [String:Setting] = [:]
        var device: Output? = speakers
        @discardableResult
        func step(_ t: Double) -> [Row] {
            mixer.sync(live,device,settings,now:t,ids:[3,4,8,9])
        }
        precondition(step(0).map(\.id) == ["one","two"] && channels.isEmpty)
        settings["one"] = a
        step(0.1)
        precondition(channels.count == 1 && channels[0].link.processes == [3,4] && channels[0].gain==42)
        settings["two"] = b
        step(0.2)
        precondition(channels.count==2 && channels[1].gain==0)
        settings["one"]?.move(to:31)
        step(0.3)
        precondition(channels.count==2 && channels[0].gain==31 && channels[1].gain==0)
        settings.removeValue(forKey:"one")
        step(0.4)
        precondition(channels[0].closed && !channels[1].closed)
        device=headphones
        step(1)
        precondition(channels[1].closed && channels.count==3 && channels[2].link.output == headphones)
        live["two"]?.processes = [8]
        step(2)
        precondition(channels[2].closed && channels.count==4 && channels[3].link.processes == [8])
        live["two"]?.processes = []
        step(2.5)
        precondition(!channels[3].closed)
        step(6)
        precondition(channels[3].closed)
        live["two"]?.processes = [9]
        step(7)
        precondition(channels.count==5 && channels[4].gain==0)
        device=nil
        step(8)
        precondition(channels[4].closed)
        print("OK • Deux apps, retour à 100 %, changement de sortie, pause et reprise.")
        device=speakers
        live["two"]?.outside = true
        precondition(step(9).last?.error != nil && channels.count==5)
        live["two"]?.outside = false
        step(10)
        channels[5].working=false
        precondition(step(11).last?.error != nil && channels[5].closed)
        step(12)
        precondition(channels.count==6)
        mixer.retry()
        step(13)
        precondition(channels.count==7)
        mixer.stop()
        precondition(channels.allSatisfy(\.closed))
        var failCount=0
        mixer.make = { _,_ in failCount+=1; throw AudioProblem("Accès refusé") }
        precondition(step(14).last?.error=="Accès refusé")
        step(15)
        precondition(failCount==1)
        settings.removeAll()
        precondition(step(16).last?.error==nil)
        print("OK • Sortie distincte, défaut simulé, nouvel essai, fermeture et refus d’accès.")
    }
}
