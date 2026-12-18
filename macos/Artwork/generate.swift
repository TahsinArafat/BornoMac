import AppKit
import CoreGraphics
import CoreText
import Foundation

// Original Borno artwork from the Bengali letter BA (ব, U+09AC).
// Render a system glyph as pixels. No upstream icon or font file is copied.
enum IconError: Error { case arguments, font, context, image, encode }

func baOutline() throws -> CGPath {
    let names = ["KohinoorBangla-Semibold", "BanglaSangamMN-Bold", "BanglaSangamMN"]
    for name in names {
        let font = CTFontCreateWithName(name as CFString, 1_000, nil)
        var character: UniChar = 0x09AC
        var glyph: CGGlyph = 0
        if CTFontGetGlyphsForCharacters(font, &character, &glyph, 1),
           glyph != 0, let outline = CTFontCreatePathForGlyph(font, glyph, nil),
           !outline.boundingBoxOfPath.isEmpty {
            return outline
        }
    }
    throw IconError.font
}

func bitmap(size: Int, outline: CGPath, menu: Bool) throws -> NSBitmapImageRep {
    let n = CGFloat(size)
    let rgb = CGColorSpace(name: CGColorSpace.sRGB)!
    guard let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8,
                              bytesPerRow: 0, space: rgb,
                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    else { throw IconError.context }
    if !menu {
        let tile = CGRect(x: n * 0.105, y: n * 0.105, width: n * 0.79, height: n * 0.79)
        let radius = n * 0.183
        let bezel = CGPath(roundedRect: tile, cornerWidth: radius, cornerHeight: radius, transform: nil)
        // The flat tile keeps even the 1024 px icon representation small.
        ctx.setFillColor(NSColor(srgbRed: 0.085, green: 0.34, blue: 0.36, alpha: 1).cgColor)
        ctx.addPath(bezel)
        ctx.fillPath()
        let rim = tile.insetBy(dx: n * 0.009, dy: n * 0.009)
        ctx.setLineWidth(n * 0.008)
        ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.29).cgColor)
        ctx.addPath(CGPath(roundedRect: rim, cornerWidth: radius * 0.94, cornerHeight: radius * 0.94, transform: nil))
        ctx.strokePath()
    }
    let glyph = outline.boundingBoxOfPath
    let cap = n * (menu ? 0.77 : 0.45)
    let ratio = min(cap / glyph.width, cap / glyph.height)
    let eye = n * (menu ? 0.49 : 0.515)
    let transform = CGAffineTransform(translationX: n * 0.5, y: eye)
        .scaledBy(x: ratio, y: ratio)
        .translatedBy(x: -glyph.midX, y: -glyph.midY)
    var drawing = transform
    guard let placed = outline.copy(using: &drawing) else { throw IconError.font }
    ctx.setFillColor(menu ? NSColor.black.cgColor
                     : NSColor(srgbRed: 0.97, green: 0.99, blue: 0.95, alpha: 1).cgColor)
    ctx.addPath(placed)
    ctx.fillPath()
    guard let image = ctx.makeImage() else { throw IconError.image }
    return NSBitmapImageRep(cgImage: image)
}

do {
    guard CommandLine.arguments.count == 2 else { throw IconError.arguments }
    let target = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
    let iconset = target.appendingPathComponent("Borno.iconset", isDirectory: true)
    try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)
    let glyph = try baOutline()
    for point in [16, 32, 128, 256, 512] {
        for scale in [1, 2] {
            let image = try bitmap(size: point * scale, outline: glyph, menu: false)
            let suffix = scale == 2 ? "@2x" : ""
            guard let png = image.representation(using: .png, properties: [:]) else { throw IconError.encode }
            try png.write(to: iconset.appendingPathComponent("icon_\(point)x\(point)\(suffix).png"))
        }
    }
    let small = try [18, 36].map { try bitmap(size: $0, outline: glyph, menu: true) }
    for representation in small { representation.size = NSSize(width: 18, height: 18) }
    guard let tiff = NSBitmapImageRep.tiffRepresentationOfImageReps(in: small),
          let preview = small.last?.representation(using: .png, properties: [:])
    else { throw IconError.encode }
    try tiff.write(to: target.appendingPathComponent("BornoMenu.tiff"))
    try preview.write(to: target.appendingPathComponent("BornoMenu-preview.png"))
    print("PASS original \(UnicodeScalar(0x09AC)!) (U+09AC) app and menu assets")
} catch {
    fputs("Could not generate Borno icon: \(error)\n", stderr)
    exit(1)
}
