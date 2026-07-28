//
//  MakeAppIcon.swift
//  Flash Tool
//
//  Draws the app icon and writes every size the asset catalog asks for.
//  Not part of the app — run it by hand after changing the artwork:
//
//      swift Tools/MakeAppIcon.swift "Flash Tool/Assets.xcassets/AppIcon.appiconset"
//

import SwiftUI
import AppKit

// Apple's macOS icon grid: a 1024 canvas with the rounded square occupying
// 824 points, leaving room for the shadow.
let canvas: CGFloat = 1024
let plate: CGFloat = 824

struct CardMark: Shape {
    /// At 16 and 32 points the artwork is redrawn larger and heavier, the way
    /// Apple ships distinct small-size versions of system icons.
    var compact = false

    func path(in rect: CGRect) -> Path {
        let s = rect.width / canvas
        func scaled(_ path: Path) -> Path {
            path.applying(CGAffineTransform(scaleX: s, y: s))
        }

        let width: CGFloat = compact ? 540 : 440
        let height: CGFloat = compact ? 690 : 604
        let origin = CGPoint(x: 512 - width / 2, y: 512 - height / 2)
        let chamfer: CGFloat = compact ? 214 : 186

        // Card body, with the chamfered corner every SD card has.
        var card = Path(
            roundedRect: CGRect(origin: origin, size: CGSize(width: width, height: height)),
            cornerRadius: compact ? 70 : 58, style: .continuous
        )
        card = card.subtracting(Path { p in
            p.move(to: origin)
            p.addLine(to: CGPoint(x: origin.x + chamfer, y: origin.y))
            p.addLine(to: CGPoint(x: origin.x, y: origin.y + chamfer))
            p.closeSubpath()
        })

        // A downward arrow knocked out of the card: writing to it.
        let shaftHalf: CGFloat = compact ? 88 : 68
        let headHalf: CGFloat = compact ? 205 : 180
        let shaftTop: CGFloat = compact ? 282 : 348
        let headBase: CGFloat = compact ? 498 : 536
        let tip: CGFloat = compact ? 800 : 736
        let shaft = Path(
            roundedRect: CGRect(
                x: 512 - shaftHalf, y: shaftTop,
                width: shaftHalf * 2, height: headBase - shaftTop + 40
            ),
            cornerRadius: 14, style: .continuous
        )
        let head = Path { p in
            p.move(to: CGPoint(x: 512 - headHalf, y: headBase))
            p.addLine(to: CGPoint(x: 512 + headHalf, y: headBase))
            p.addLine(to: CGPoint(x: 512, y: tip))
            p.closeSubpath()
        }
        card = card.subtracting(shaft.union(head))

        return scaled(card)
    }
}

struct IconView: View {
    /// Below 64 points the shadows just smear, so they are dropped.
    var small = false

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 185, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [
                            Color(red: 0.35, green: 0.62, blue: 1.00),
                            Color(red: 0.11, green: 0.31, blue: 0.86),
                        ],
                        startPoint: .top, endPoint: .bottom
                    )
                )
                .overlay(
                    // Soft light across the top, the way Apple's plates catch light.
                    RoundedRectangle(cornerRadius: 185, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [.white.opacity(0.22), .white.opacity(0.0)],
                                startPoint: .top, endPoint: .center
                            )
                        )
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 185, style: .continuous)
                        .strokeBorder(.white.opacity(0.16), lineWidth: 3)
                )
                .frame(width: plate, height: plate)
                .shadow(color: .black.opacity(small ? 0 : 0.28), radius: 26, y: 14)

            CardMark(compact: small)
                .fill(.white)
                .frame(width: plate, height: plate)
                .shadow(color: .black.opacity(small ? 0 : 0.16), radius: 8, y: 5)
        }
        .frame(width: canvas, height: canvas)
    }
}

@MainActor
func render(size: CGFloat, to url: URL) {
    let renderer = ImageRenderer(content: IconView(small: size <= 32))
    renderer.scale = size / canvas
    guard let image = renderer.nsImage,
          let tiff = image.tiffRepresentation,
          let rep = NSBitmapImageRep(data: tiff),
          let png = rep.representation(using: .png, properties: [:])
    else {
        print("failed at \(size)")
        return
    }
    try? png.write(to: url)
    print("wrote \(url.lastPathComponent) (\(rep.pixelsWide)x\(rep.pixelsHigh))")
}

let outputDirectory = URL(fileURLWithPath: CommandLine.arguments[1])
try? FileManager.default.createDirectory(at: outputDirectory, withIntermediateDirectories: true)

let variants: [(String, CGFloat)] = [
    ("icon_16x16", 16), ("icon_16x16@2x", 32),
    ("icon_32x32", 32), ("icon_32x32@2x", 64),
    ("icon_128x128", 128), ("icon_128x128@2x", 256),
    ("icon_256x256", 256), ("icon_256x256@2x", 512),
    ("icon_512x512", 512), ("icon_512x512@2x", 1024),
]

MainActor.assumeIsolated {
    for (name, size) in variants {
        render(size: size, to: outputDirectory.appendingPathComponent(name + ".png"))
    }
}
