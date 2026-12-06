// Draws History.icns: the TextMate flower with a small vertical commit graph
// on its right, in the colours of History's lanes: a blue line of commits,
// and a pink branch leaving it and merging back (the merge's dot is hollow,
// as in the app). Run from the repository root:
//
//   swift Applications/History/resources/make_icon.swift
//
// It reads TextMate's own icon (Applications/TextMate/icons/TextMate.icns),
// writes Applications/History/resources/History.icns, and leaves a 1024 px
// preview next to it as History-preview.png (not committed).

import AppKit

let root      = FileManager.default.currentDirectoryPath
let flowerURL = URL(fileURLWithPath: "\(root)/Applications/TextMate/icons/TextMate.icns")
let outputDir = URL(fileURLWithPath: "\(root)/Applications/History/resources")

guard let flowerIcon = NSImage(contentsOf: flowerURL),
      let flower = flowerIcon.cgImage(forProposedRect: nil, context: nil, hints: [.ctm: NSAffineTransform(transform: AffineTransform(scale: 2))]) else {
	fatalError("cannot read \(flowerURL.path)")
}

let blue = NSColor(srgbRed: 0.00, green: 0.48, blue: 1.00, alpha: 1).cgColor // systemBlue, the first lane
let pink = NSColor(srgbRed: 1.00, green: 0.18, blue: 0.45, alpha: 1).cgColor // systemPink, the second

// Everything is laid out on a 1024 × 1024 canvas, origin at the bottom left.
// Shadows are not scaled by the context's transform, so they are scaled here.
var shadowScale: CGFloat = 1

let lineWidth: CGFloat = 34, outline: CGFloat = 16, dotRadius: CGFloat = 44
let mainY: CGFloat = 800, branchY: CGFloat = 928

// A lane: a white outline with a shadow, then the colour on top.
func strokeLane (_ context: CGContext, _ path: CGPath, color: CGColor)
{
	context.saveGState()
	context.setShadow(offset: CGSize(width: 0, height: -8 * shadowScale), blur: 20 * shadowScale, color: NSColor(white: 0, alpha: 0.4).cgColor)
	context.addPath(path)
	context.setStrokeColor(NSColor.white.cgColor)
	context.setLineWidth(lineWidth + 2 * outline)
	context.setLineCap(.round)
	context.strokePath()
	context.restoreGState()

	context.addPath(path)
	context.setStrokeColor(color)
	context.setLineWidth(lineWidth)
	context.setLineCap(.round)
	context.strokePath()
}

// A commit: a white ring around a filled dot, or a hollow one for a merge.
func drawDot (_ context: CGContext, x: CGFloat, y: CGFloat, color: CGColor, hollow: Bool = false)
{
	let outer = CGRect(x: x - dotRadius - outline, y: y - dotRadius - outline, width: 2 * (dotRadius + outline), height: 2 * (dotRadius + outline))
	context.setFillColor(NSColor.white.cgColor)
	context.fillEllipse(in: outer)
	let dot = CGRect(x: x - dotRadius, y: y - dotRadius, width: 2 * dotRadius, height: 2 * dotRadius)
	context.setFillColor(color)
	context.fillEllipse(in: dot)
	if hollow
	{
		context.setFillColor(NSColor.white.cgColor)
		context.fillEllipse(in: dot.insetBy(dx: 18, dy: 18))
	}
}

func render (pixels: Int) -> NSBitmapImageRep
{
	let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
	let graphics = NSGraphicsContext(bitmapImageRep: rep)!
	let context = graphics.cgContext
	context.interpolationQuality = .high
	shadowScale = CGFloat(pixels) / 1024
	context.scaleBy(x: shadowScale, y: shadowScale)

	// The flower fills the lower part, with a shadow.
	context.saveGState()
	context.setShadow(offset: CGSize(width: 0, height: -14 * shadowScale), blur: 36 * shadowScale, color: NSColor(white: 0, alpha: 0.45).cgColor)
	let size: CGFloat = 780
	context.draw(flower, in: CGRect(x: 410 - size / 2, y: 470 - size / 2, width: size, height: size))
	context.restoreGState()

	// On its right, the graph: drawn as a row from left (older) to right
	// (newer), the branch above it, then turned 90° clockwise about its centre
	// (510, 864), flipped top to bottom and moved to the right-hand side: the
	// newest commit is at the top, as in the app, with the branch to the right.
	// The branch leaves the main line at the first commit and merges back at
	// the last but one.
	context.translateBy(x: 800, y: 512)
	context.scaleBy(x: 1, y: -1)
	context.rotate(by: -.pi / 2)
	context.translateBy(x: -510, y: -864)
	let fork: CGFloat = 290, merge: CGFloat = 690, bend: CGFloat = 90
	let branch = CGMutablePath()
	branch.move(to: CGPoint(x: fork, y: mainY))
	branch.addCurve(to: CGPoint(x: fork + bend, y: branchY), control1: CGPoint(x: fork + bend / 2, y: mainY), control2: CGPoint(x: fork + bend / 2, y: branchY))
	branch.addLine(to: CGPoint(x: merge - bend, y: branchY))
	branch.addCurve(to: CGPoint(x: merge, y: mainY), control1: CGPoint(x: merge - bend / 2, y: branchY), control2: CGPoint(x: merge - bend / 2, y: mainY))
	let main = CGMutablePath()
	main.move(to: CGPoint(x: 160, y: mainY))
	main.addLine(to: CGPoint(x: 860, y: mainY))

	strokeLane(context, branch, color: pink)
	strokeLane(context, main, color: blue)
	drawDot(context, x: fork, y: mainY, color: blue)
	drawDot(context, x: 490, y: mainY, color: blue)
	drawDot(context, x: 490, y: branchY, color: pink)
	drawDot(context, x: merge, y: mainY, color: blue, hollow: true)
	drawDot(context, x: 860, y: mainY, color: blue)
	return rep
}

let iconset = FileManager.default.temporaryDirectory.appendingPathComponent("History-\(UUID().uuidString).iconset")
try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)
for (points, scales) in [ (16, [1, 2]), (32, [1, 2]), (128, [1, 2]), (256, [1, 2]), (512, [1, 2]) ]
{
	for scale in scales
	{
		let name = scale == 1 ? "icon_\(points)x\(points).png" : "icon_\(points)x\(points)@2x.png"
		let png = render(pixels: points * scale).representation(using: .png, properties: [:])!
		try png.write(to: iconset.appendingPathComponent(name))
	}
}
try render(pixels: 1024).representation(using: .png, properties: [:])!.write(to: outputDir.appendingPathComponent("History-preview.png"))

let iconutil = Process()
iconutil.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
iconutil.arguments = [ "-c", "icns", "-o", outputDir.appendingPathComponent("History.icns").path, iconset.path ]
try iconutil.run()
iconutil.waitUntilExit()
try? FileManager.default.removeItem(at: iconset)
guard iconutil.terminationStatus == 0 else { fatalError("iconutil failed") }
print("wrote \(outputDir.appendingPathComponent("History.icns").path)")
