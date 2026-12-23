// Writes the app icon as an Icon Composer document (.icon) for actool. build.sh compiles it with the app's own mark:
//   swiftc -parse-as-library Sources/Kit/Mark.swift Sources/<App>/BrandMark.swift scripts/make-icon.swift -o make-icon
//   ./make-icon <out.icon>
// Every part of the mark is its own layer of the system's glass, on a tile of ink that is lighter at the top.
// macOS makes the dark, clear and tinted icons from the layers itself.
import AppKit

@main
enum MakeIcon {
    static let side = 1024

    static func image(of layer: MarkLayer) -> Data? {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let size = CGFloat(side), share = BrandMark.share
        context.translateBy(x: 0, y: size)
        context.scaleBy(x: 1, y: -1)
        context.translateBy(x: size * (1 - share) / 2, y: size * (1 - share) / 2)
        context.scaleBy(x: size * share / Mark.grid, y: size * share / Mark.grid)
        Mark.draw([layer], in: context)
        return context.makeImage().flatMap { NSBitmapImageRep(cgImage: $0).representation(using: .png, properties: [:]) }
    }

    static var document: String {
        func fill(_ top: String, _ bottom: String) -> String {
            """
            { "linear-gradient" : [ "srgb:\(top),1.00000", "srgb:\(bottom),1.00000" ],
              "orientation" : { "start" : { "x" : 0.5, "y" : 0 }, "stop" : { "x" : 0.5, "y" : 0.9 } } }
            """
        }
        let groups = BrandMark.layers.map { layer in
            """
            { "layers" : [ { "glass" : true, "image-name" : "\(layer.name).png", "name" : "\(layer.name)" } ],
              "shadow" : { "kind" : "neutral", "opacity" : 0.35 }, "specular" : true, "translucency" : { "enabled" : false, "value" : 0.5 } }
            """
        }.joined(separator: ",\n")
        return """
        { "fill-specializations" : [
            { "value" : \(fill("0.20000,0.28000,0.32500", "0.10588,0.14902,0.17255")) },
            { "appearance" : "dark", "value" : \(fill("0.13000,0.18200,0.21000", "0.06000,0.08600,0.10200")) } ],
          "groups" : [ \(groups) ],
          "supported-platforms" : { "squares" : [ "macOS" ] } }
        """
    }

    static func main() {
        guard CommandLine.arguments.count == 2 else {
            FileHandle.standardError.write(Data("usage: make-icon <out.icon>\n".utf8))
            exit(2)
        }
        let out = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        do {
            let assets = out.appendingPathComponent("Assets", isDirectory: true)
            try FileManager.default.createDirectory(at: assets, withIntermediateDirectories: true)
            try Data(document.utf8).write(to: out.appendingPathComponent("icon.json"))
            for layer in BrandMark.layers {
                guard let data = image(of: layer) else { throw CocoaError(.fileWriteUnknown) }
                try data.write(to: assets.appendingPathComponent("\(layer.name).png"))
            }
        } catch {
            FileHandle.standardError.write(Data("icon rendering failed: \(error.localizedDescription)\n".utf8))
            exit(1)
        }
    }
}
