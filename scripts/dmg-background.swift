// Draws the disk image's window: ink, an arrow from the app to Applications, and what to do.
//   swiftc -parse-as-library scripts/dmg-background.swift -o dmg-background && ./dmg-background <App> <font.ttf> <out.tiff>
// The picture holds 1x and 2x, so it is sharp on every display.
import AppKit

@main
enum Background {
    static let size = NSSize(width: 600, height: 400)
    static let ink = NSColor(srgbRed: 0x1B / 255.0, green: 0x26 / 255.0, blue: 0x2C / 255.0, alpha: 1)
    static let ice = NSColor(srgbRed: 0xBB / 255.0, green: 0xE1 / 255.0, blue: 0xFA / 255.0, alpha: 1)
    static let accent = NSColor(srgbRed: 0x32 / 255.0, green: 0x82 / 255.0, blue: 0xB8 / 255.0, alpha: 1)

    static func text(_ string: String, _ face: String, _ size: CGFloat, _ color: NSColor, centre: CGFloat) {
        let style = NSMutableParagraphStyle()
        style.alignment = .center
        let font = NSFont(name: face, size: size) ?? .systemFont(ofSize: size)
        let drawn = NSAttributedString(string: string, attributes: [.font: font, .foregroundColor: color, .paragraphStyle: style])
        let height = drawn.boundingRect(with: NSSize(width: 520, height: 200), options: .usesLineFragmentOrigin).height
        drawn.draw(with: NSRect(x: 40, y: centre - height / 2, width: 520, height: height), options: .usesLineFragmentOrigin)
    }

    static func picture(scale: CGFloat, app: String) -> NSBitmapImageRep? {
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * scale), pixelsHigh: Int(size.height * scale), bitsPerSample: 8,
                                         samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
        rep.size = size
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        // Finder writes icon names in black or white by the system's appearance, so the ground under them
        // is a mid tone that carries both.
        ink.setFill()
        NSRect(origin: .zero, size: size).fill()
        ice.withAlphaComponent(0.34).setFill()
        NSBezierPath(roundedRect: NSRect(x: 40, y: 104, width: 520, height: 196), xRadius: 24, yRadius: 24).fill()
        text("Install \(app)", "IBMPlexSans-Light", 26, ice, centre: 348)
        let arrow = NSBezierPath()
        arrow.move(to: NSPoint(x: 262, y: 212))
        arrow.line(to: NSPoint(x: 334, y: 212))
        arrow.move(to: NSPoint(x: 316, y: 230))
        arrow.line(to: NSPoint(x: 336, y: 212))
        arrow.line(to: NSPoint(x: 316, y: 194))
        arrow.lineWidth = 6
        arrow.lineCapStyle = .round
        arrow.lineJoinStyle = .round
        ice.setStroke()
        arrow.stroke()
        text("Drag \(app) onto Applications, then open it from there.", "IBMPlexSans-Regular", 13, ice.withAlphaComponent(0.8), centre: 72)
        text("The first time, macOS asks you to confirm: System Settings, Privacy & Security, Open Anyway.", "IBMPlexSans-Regular", 11.5, ice.withAlphaComponent(0.55), centre: 44)
        return rep
    }

    static func main() {
        let arguments = CommandLine.arguments
        guard arguments.count == 4 else {
            FileHandle.standardError.write(Data("usage: dmg-background <App> <font.ttf> <out.tiff>\n".utf8))
            exit(2)
        }
        CTFontManagerRegisterFontsForURL(URL(fileURLWithPath: arguments[2]) as CFURL, .process, nil)
        guard let one = picture(scale: 1, app: arguments[1]), let two = picture(scale: 2, app: arguments[1]),
              let data = NSBitmapImageRep.tiffRepresentationOfImageReps(in: [one, two]),
              (try? data.write(to: URL(fileURLWithPath: arguments[3]))) != nil else {
            FileHandle.standardError.write(Data("the disk image picture could not be drawn\n".utf8))
            exit(1)
        }
    }
}
