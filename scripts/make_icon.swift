#!/usr/bin/env swift
// Renders the SpaceBridge app icon with CoreGraphics.
// Usage: swift scripts/make_icon.swift <variant a|b|c> <out-dir>
// Writes <out-dir>/square-1024.png (full-bleed, for iOS/watchOS) and
// <out-dir>/mac-1024.png (macOS squircle with padding and shadow).
import AppKit
import CoreGraphics

let args = CommandLine.arguments
let variant = args.count > 1 ? args[1] : "a"
let outDir = args.count > 2 ? args[2] : "."
let S: CGFloat = 1024

func rgb(_ hex: UInt32, _ a: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat((hex >> 16) & 0xff) / 255,
            green: CGFloat((hex >> 8) & 0xff) / 255,
            blue: CGFloat(hex & 0xff) / 255, alpha: a)
}
let space = CGColorSpace(name: CGColorSpace.sRGB)!
func gradient(_ colors: [CGColor], _ locs: [CGFloat]? = nil) -> CGGradient {
    CGGradient(colorsSpace: space, colors: colors as CFArray, locations: locs)!
}

/// Draws the icon artwork into a 1024x1024 square (y-up coordinates).
func drawArt(_ c: CGContext) {
    let full = CGRect(x: 0, y: 0, width: S, height: S)

    switch variant {
    case "b": // Bright gradient background, stacked white arches
        c.drawLinearGradient(gradient([rgb(0x2563EB), rgb(0x7C3AED)]),
                             start: CGPoint(x: 0, y: S), end: CGPoint(x: S, y: 0), options: [])
    case "c": // Midnight background, letter-mark
        c.drawLinearGradient(gradient([rgb(0x111827), rgb(0x0B1220)]),
                             start: CGPoint(x: 0, y: S), end: CGPoint(x: 0, y: 0), options: [])
    default: // Deep space background
        c.drawLinearGradient(gradient([rgb(0x1A1F4D), rgb(0x070A1C)]),
                             start: CGPoint(x: 0, y: S), end: CGPoint(x: S * 0.4, y: 0), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    }
    // Soft glow behind the mark
    c.drawRadialGradient(gradient([rgb(0x7C6CFF, variant == "b" ? 0.0 : 0.35), rgb(0x7C6CFF, 0)]),
                         startCenter: CGPoint(x: S/2, y: S*0.52), startRadius: 0,
                         endCenter: CGPoint(x: S/2, y: S*0.52), endRadius: S*0.55, options: [])
    _ = full

    let brand = gradient([rgb(0x22D3EE), rgb(0x818CF8), rgb(0xE879F9)], [0, 0.55, 1])

    func strokeArc(center: CGPoint, r: CGFloat, from a0: CGFloat, to a1: CGFloat,
                   width: CGFloat, clockwise: Bool, fill: (CGContext, CGRect) -> Void) {
        c.saveGState()
        c.setLineWidth(width); c.setLineCap(.round)
        c.addArc(center: center, radius: r, startAngle: a0, endAngle: a1, clockwise: clockwise)
        c.replacePathWithStrokedPath(); c.clip()
        fill(c, CGRect(x: center.x - r - width, y: center.y - r - width,
                       width: 2 * (r + width), height: 2 * (r + width)))
        c.restoreGState()
    }
    func solid(_ col: CGColor) -> (CGContext, CGRect) -> Void { { c, r in c.setFillColor(col); c.fill(r) } }
    func horiz(_ g: CGGradient) -> (CGContext, CGRect) -> Void {
        { c, r in c.drawLinearGradient(g, start: CGPoint(x: r.minX, y: 0), end: CGPoint(x: r.maxX, y: 0), options: []) }
    }
    func roundedBar(_ rect: CGRect, _ fill: (CGContext, CGRect) -> Void) {
        c.saveGState()
        c.addPath(CGPath(roundedRect: rect, cornerWidth: rect.height/2, cornerHeight: rect.height/2, transform: nil))
        c.clip(); fill(c, rect); c.restoreGState()
    }

    switch variant {
    case "b":
        // Three nested arches = a bridge, and layers of storage.
        let ctr = CGPoint(x: S/2, y: 370)
        let w: CGFloat = 70
        for (i, r) in [CGFloat(300), 195, 90].enumerated() {
            strokeArc(center: ctr, r: r, from: .pi, to: 0, width: w, clockwise: true,
                      fill: solid(CGColor(gray: 1, alpha: [1.0, 0.72, 0.45][i])))
        }
    case "c":
        // "S" built from two half-arcs: the bridge span, mirrored.
        let r: CGFloat = 150, w: CGFloat = 96
        strokeArc(center: CGPoint(x: S/2, y: S/2 + r), r: r, from: -.pi/2, to: .pi * 0.15,
                  width: w, clockwise: true, fill: horiz(brand))
        strokeArc(center: CGPoint(x: S/2, y: S/2 - r), r: r, from: .pi/2, to: -.pi * 0.85,
                  width: w, clockwise: false, fill: horiz(brand))
    default:
        // A single arch that is also a storage gauge, standing on a deck.
        let ctr = CGPoint(x: S/2, y: 400)
        let r: CGFloat = 280, w: CGFloat = 104
        // track
        strokeArc(center: ctr, r: r, from: .pi, to: 0, width: w, clockwise: true,
                  fill: solid(CGColor(gray: 1, alpha: 0.12)))
        // filled portion (~78%)
        let end = CGFloat.pi * (1 - 0.78)
        strokeArc(center: ctr, r: r, from: .pi, to: end, width: w, clockwise: true, fill: horiz(brand))
        // glowing head
        let head = CGPoint(x: ctr.x + r * cos(end), y: ctr.y + r * sin(end))
        c.drawRadialGradient(gradient([rgb(0xFFFFFF, 0.9), rgb(0xE879F9, 0)]),
                             startCenter: head, startRadius: 0, endCenter: head, endRadius: 120, options: [])
        c.setFillColor(CGColor(gray: 1, alpha: 1))
        c.fillEllipse(in: CGRect(x: head.x - 22, y: head.y - 22, width: 44, height: 44))
        // deck
        roundedBar(CGRect(x: S/2 - 360, y: ctr.y - 120, width: 720, height: 48), solid(CGColor(gray: 1, alpha: 0.95)))
    }
}

func render(_ size: CGFloat, mac: Bool) -> CGImage {
    let c = CGContext(data: nil, width: Int(size), height: Int(size), bitsPerComponent: 8, bytesPerRow: 0,
                      space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    c.interpolationQuality = .high
    let k = size / S
    c.scaleBy(x: k, y: k)
    if mac {
        // macOS Big Sur+ grid: 824pt body inset 100pt, ~185pt corner radius, drop shadow.
        let body = CGRect(x: 100, y: 100, width: 824, height: 824)
        let path = CGPath(roundedRect: body, cornerWidth: 185, cornerHeight: 185, transform: nil)
        c.saveGState()
        c.setShadow(offset: CGSize(width: 0, height: -10), blur: 28, color: CGColor(gray: 0, alpha: 0.35))
        c.addPath(path); c.setFillColor(CGColor(gray: 0, alpha: 1)); c.fillPath()
        c.restoreGState()
        c.saveGState()
        c.addPath(path); c.clip()
        c.translateBy(x: 100, y: 100); c.scaleBy(x: 824/S, y: 824/S)
        drawArt(c)
        c.restoreGState()
    } else {
        drawArt(c)
    }
    return c.makeImage()!
}

func save(_ img: CGImage, _ path: String) {
    let rep = NSBitmapImageRep(cgImage: img)
    try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: path))
}

save(render(1024, mac: false), "\(outDir)/square-1024.png")
save(render(1024, mac: true), "\(outDir)/mac-1024.png")
for s in [16, 32, 64, 128, 256, 512] { save(render(CGFloat(s), mac: true), "\(outDir)/mac-\(s).png") }
print("ok \(variant) -> \(outDir)")
