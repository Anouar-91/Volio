import Foundation
import AppKit

// Encapsulation des représentations PNG de la marque dans un conteneur ICNS.
func chunk(_ code: String, _ bytes: Data) -> Data {
    var count = UInt32(bytes.count + 8).bigEndian
    var data = Data(code.utf8)
    withUnsafeBytes(of: &count) { data.append(contentsOf:$0) }
    data.append(bytes)
    return data
}
let icons = [
    ("icp4","16x16"), ("icp5","32x32"), ("icp6","32x32@2x"), ("ic07","128x128"),
    ("ic08","256x256"), ("ic09","512x512"), ("ic10","512x512@2x"),
    ("ic11","16x16@2x"), ("ic12","32x32@2x"), ("ic13","128x128@2x"), ("ic14","256x256@2x")
]
var pieces = Data()
for (code,name) in icons {
    let source = URL(fileURLWithPath:CommandLine.arguments[1]+"/icon_"+name+".png")
    pieces.append(chunk(code,try Data(contentsOf: source)))
}
let destination = URL(fileURLWithPath: CommandLine.arguments[2])
try chunk("icns",pieces).write(to:destination)
guard let image = NSImage(contentsOf:destination), image.isValid else { fatalError("Icône illisible") }
print("AppIcon.icns • \(image.representations.count) représentations")
