import SwiftUI
import AppKit

let source = URL(fileURLWithPath: CommandLine.arguments[1])
let directory = URL(fileURLWithPath: CommandLine.arguments[2], isDirectory: true)
guard let bitmap = NSBitmapImageRep(data: try Data(contentsOf: source)), let artwork = bitmap.cgImage,
      artwork.width == artwork.height, artwork.width >= 1024 else {
    fatalError("Expected square icon artwork of at least 1024 pixels at \(source.path)")
}

func canvas(_ size: Int) -> CGContext {
    let context = CGContext(data:nil, width:size, height:size, bitsPerComponent:8, bytesPerRow:0,
        space:CGColorSpace(name:CGColorSpace.sRGB)!, bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!
    context.interpolationQuality = .high
    return context
}

// Render the macOS mask and shadow once so the smallest representations
// get the same antialiased edges and ribbon detail as the Retina icon.
let master = canvas(1024)
let frame = CGRect(x:100, y:100, width:824, height:824)
let tile = RoundedRectangle(cornerRadius:185, style:.continuous).path(in:frame).cgPath
master.saveGState()
master.setShadow(offset:CGSize(width:0, height:-12), blur:20, color:CGColor(gray:0,alpha:0.27))
master.addPath(tile)
master.fillPath()
master.restoreGState()

master.addPath(tile)
master.clip()
master.draw(artwork, in:frame)
master.addPath(tile)
master.setStrokeColor(CGColor(gray:1,alpha:0.15))
master.setLineWidth(7)
master.strokePath()

let icon = master.makeImage()!
for size in [16,32,128,256,512] {
    for factor in [1,2] {
        let pixels = size * factor
        let context = canvas(pixels)
        context.draw(icon, in:CGRect(x:0,y:0,width:pixels,height:pixels))
        let rep = NSBitmapImageRep(cgImage:context.makeImage()!)
        let suffix = factor == 2 ? "@2x" : ""
        let name = "icon_\(size)x\(size)\(suffix).png"
        try rep.representation(using:.png,properties:[:])!.write(to:directory.appendingPathComponent(name))
    }
}
