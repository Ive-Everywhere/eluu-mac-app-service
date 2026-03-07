#!/usr/bin/env swift
import AppKit
import Foundation

// DMG background image — oversized (2000x2000 @2x) so dark fill covers any window size.
// Finder anchors the background image top-left to the content area top-left.
// Contains: title, subtitle, arrow, and folder icon. No icon labels.

let canvasLogical: CGFloat = 2000
let scale: CGFloat = 2
let canvasPixels = Int(canvasLogical * scale)

let windowW: CGFloat = 540

guard let bitmapRep = NSBitmapImageRep(
    bitmapDataPlanes: nil,
    pixelsWide: canvasPixels,
    pixelsHigh: canvasPixels,
    bitsPerSample: 8,
    samplesPerPixel: 4,
    hasAlpha: true,
    isPlanar: false,
    colorSpaceName: .calibratedRGB,
    bytesPerRow: 0,
    bitsPerPixel: 0
) else {
    print("Error: Failed to create bitmap")
    exit(1)
}

bitmapRep.size = NSSize(width: canvasLogical, height: canvasLogical)

let ctx = NSGraphicsContext(bitmapImageRep: bitmapRep)!
NSGraphicsContext.current = ctx

// Near-black background
let bgColor = NSColor(red: 26/255, green: 23/255, blue: 23/255, alpha: 1.0)
bgColor.setFill()
NSRect(x: 0, y: 0, width: canvasLogical, height: canvasLogical).fill()

let cream = NSColor(red: 240/255, green: 232/255, blue: 216/255, alpha: 1.0)
let creamFaded = NSColor(red: 240/255, green: 232/255, blue: 216/255, alpha: 0.5)

func jerseyFont(size: CGFloat) -> NSFont {
    if let f = NSFont(name: "Jersey10-Regular", size: size) { return f }
    if let f = NSFont(name: "Jersey 10", size: size) { return f }
    print("Warning: Jersey 10 font not found, using system bold")
    return NSFont.systemFont(ofSize: size, weight: .bold)
}

// Helper: convert Finder coords (origin top-left, y down) to image coords (origin bottom-left, y up)
func imgY(_ finderY: CGFloat) -> CGFloat {
    return canvasLogical - finderY
}

// === Title "Eluu AI" — ~30pt from top ===
let titleFont = jerseyFont(size: 38)
let titleAttrs: [NSAttributedString.Key: Any] = [.font: titleFont, .foregroundColor: cream]
let title = "Eluu AI" as NSString
let titleSize = title.size(withAttributes: titleAttrs)
title.draw(at: NSPoint(x: (windowW - titleSize.width) / 2, y: imgY(30 + titleSize.height)),
           withAttributes: titleAttrs)

// === Subtitle — below title ===
let subFont = jerseyFont(size: 18)
let subAttrs: [NSAttributedString.Key: Any] = [.font: subFont, .foregroundColor: creamFaded]
let sub = "Drag to Applications to install" as NSString
let subSize = sub.size(withAttributes: subAttrs)
sub.draw(at: NSPoint(x: (windowW - subSize.width) / 2, y: imgY(75 + subSize.height)),
         withAttributes: subAttrs)

// === Icon positions (Finder coords: center of icon) ===
// Left icon (app): Finder {135, 200}
// Right icon (Applications): Finder {405, 200}
// Icon size in Finder: 80pt, so icon spans from y-40 to y+40
let leftIconCenterX: CGFloat = 135
let rightIconCenterX: CGFloat = 405
let iconCenterY: CGFloat = 200  // Finder Y for icon centers

// === Dashed arrow between icons ===
let arrowFinderY: CGFloat = iconCenterY  // same height as icon centers
let arrowColor = NSColor(red: 240/255, green: 232/255, blue: 216/255, alpha: 0.35)
arrowColor.setStroke()
arrowColor.setFill()

let arrowPath = NSBezierPath()
arrowPath.lineWidth = 2.5
arrowPath.setLineDash([8, 5], count: 2, phase: 0)
arrowPath.move(to: NSPoint(x: 200, y: imgY(arrowFinderY)))
arrowPath.line(to: NSPoint(x: 340, y: imgY(arrowFinderY)))
arrowPath.stroke()

let arrowHead = NSBezierPath()
arrowHead.move(to: NSPoint(x: 340, y: imgY(arrowFinderY)))
arrowHead.line(to: NSPoint(x: 325, y: imgY(arrowFinderY) + 10))
arrowHead.line(to: NSPoint(x: 325, y: imgY(arrowFinderY) - 10))
arrowHead.close()
arrowHead.fill()

// === Draw folder icon at the Applications position ===
let scriptDir = (CommandLine.arguments[0] as NSString).deletingLastPathComponent
let folderIconPath = (scriptDir as NSString).appendingPathComponent("folder-icon.png")

if let folderImage = NSImage(contentsOfFile: folderIconPath) {
    let iconDrawSize: CGFloat = 64  // slightly smaller than Finder's 80 to fit within icon area
    let aspectRatio = folderImage.size.height / folderImage.size.width
    let drawH = iconDrawSize * aspectRatio
    let folderX = rightIconCenterX - iconDrawSize / 2
    // Icon center is at iconCenterY in Finder coords, draw icon centered vertically
    let folderFinderTop = iconCenterY - drawH / 2
    folderImage.draw(in: NSRect(x: folderX, y: imgY(folderFinderTop + drawH), width: iconDrawSize, height: drawH),
                     from: .zero, operation: .sourceOver, fraction: 1.0)
} else {
    print("Warning: folder-icon.png not found at \(folderIconPath)")
}

NSGraphicsContext.current = nil

guard let pngData = bitmapRep.representation(using: .png, properties: [:]) else {
    print("Error: Failed to create PNG")
    exit(1)
}

let outputPath = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "dmg-background.png"
try! pngData.write(to: URL(fileURLWithPath: outputPath))
print("Background saved to: \(outputPath)")
