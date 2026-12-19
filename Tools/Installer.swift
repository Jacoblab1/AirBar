import AppKit

// Finder renders the draggable icons and their localized labels on top of this
// view. Coordinates here are in points, from the top left of the content area.
let output = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let width = 640, height = 408
let bounds = NSRect(x: 0, y: 0, width: width, height: height)
typealias Point = NSPoint
func color(_ rgb: Int, _ alpha: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat(rgb >> 16) / 255, green: CGFloat(rgb >> 8 & 255) / 255,
            blue: CGFloat(rgb & 255) / 255, alpha: alpha)
}
func text(_ title: String, y: CGFloat, size: CGFloat, weight: NSFont.Weight, ink: Int) {
    let label = NSAttributedString(string: title, attributes: [
        .font: NSFont.systemFont(ofSize:size, weight:weight), .foregroundColor:color(ink),
        .kern: size > 24 ? -0.9 : 0
    ])
    label.draw(at: Point(x: round((bounds.width - label.size().width)/2), y:y))
}
func stroke(_ points: [Point], color: NSColor, width: CGFloat) {
    let line = NSBezierPath()
    line.move(to:points[0])
    for p in points.dropFirst() { line.line(to:p) }
    line.lineWidth = width
    line.lineCapStyle = .round
    line.lineJoinStyle = .round
    color.setStroke()
    line.stroke()
}

// Midpoint displacement gives each ridge a stable, irregular alpine profile.
struct Terrain {
    var seed: UInt64 = 84
    mutating func random() -> CGFloat {
        seed = seed &* 6364136223846793005 &+ 1442695040888963407
        return CGFloat(seed >> 32) / CGFloat(UInt32.max)
    }
    mutating func edge(_ path: NSBezierPath, from a: Point, to b: Point, roughness: CGFloat) {
        let dx = abs(b.x - a.x)
        if dx < 1.1 { path.line(to:b); return }
        let m = Point(x:(a.x+b.x)/2, y:(a.y+b.y)/2 + (random()-0.5)*sqrt(dx)*roughness)
        edge(path, from:a, to:m, roughness:roughness)
        edge(path, from:m, to:b, roughness:roughness)
    }
    mutating func ridge(_ anchors: [(CGFloat,CGFloat)], _ top: Int, _ bottom: Int, _ roughness: CGFloat = 1.4) {
        let points = anchors.map { Point(x:$0.0, y:$0.1) }
        let shape = NSBezierPath()
        shape.move(to:points[0])
        for (a,b) in zip(points,points.dropFirst()) { edge(shape, from:a, to:b, roughness:roughness) }
        shape.line(to:Point(x:640,y:408))
        shape.line(to:Point(x:0,y:408))
        shape.close()
        NSGradient(starting:color(top),ending:color(bottom))!.draw(in:shape,angle:90)
    }
}
func draw() {
    NSGradient(colors:[color(0xC5EEF7), color(0xE6F9F8), color(0xF4FDF8),
                       color(0xFFF2D7), color(0xBEEDE6)])!.draw(in:bounds,angle:90)
    let glow = Point(x:527,y:309)
    NSGradient(starting:color(0xFFD381,0.72),ending:color(0xFFEDB2,0))!
        .draw(fromCenter:glow, radius:0, toCenter:glow, radius:138, options:[])
    color(0xFFFEF2).setFill()
    NSBezierPath(ovalIn: NSRect(x:500,y:282,width:54,height:54)).fill()
    var terrain = Terrain()
    terrain.ridge([(0,272),(24,280),(72,307),(105,295),(152,332),(206,305),
                   (239,318),(311,279),(332,298),(357,291),(407,328),(441,301),
                   (488,322),(520,311),(567,322),(620,276),(640,284)], 0xB8DDD9,0xFFF5D8)
    terrain.ridge([(0,312),(42,294),(75,316),(124,302),(155,321),(198,338),
                   (230,332),(288,354),(360,319),(409,344),(457,316),(500,339),
                   (547,324),(579,307),(602,312),(640,283)], 0x7CC4CC,0xD0F2E3)
    terrain.ridge([(0,283),(48,310),(120,346),(181,331),(263,374),(348,349),
                   (376,356),(438,333),(516,359),(590,325),(640,320)], 0x4CACC0,0xABE6D8)
    terrain.ridge([(0,326),(51,331),(143,369),(233,373),(300,389),(419,356),
                   (451,366),(529,333),(559,344),(640,309)], 0x238FA7,0x64CAB6,1.15)
    terrain.ridge([(0,348),(54,355),(138,387),(254,405),(367,379),(433,391),
                   (516,367),(565,373),(640,340)], 0x146E8C,0x2E9D9F,0.95)
    terrain.ridge([(0,362),(83,388),(160,396),(236,412),(355,420),(447,399),
                   (567,382),(640,359)],0x0E4A69,0x166979,0.85)

    text("AirBar",y:36,size:36,weight:.bold,ink:0x103952)
    text("Drag AirBar to Applications to install.",y:86,size:16,weight:.medium,ink:0x30586B)
    let teal = color(0x188B9B)
    stroke([Point(x:286,y:192), Point(x:354,y:192)],color:teal,width:4)
    stroke([Point(x:338,y:176), Point(x:354,y:192), Point(x:338,y:208)],color:teal,width:4)
}

for scale in 1...2 {
    let bitmap = NSBitmapImageRep(bitmapDataPlanes:nil, pixelsWide:width*scale,
        pixelsHigh:height*scale, bitsPerSample:8, samplesPerPixel:4, hasAlpha:true,
        isPlanar:false, colorSpaceName:.deviceRGB, bytesPerRow:0, bitsPerPixel:0)!
    let context = NSGraphicsContext(bitmapImageRep:bitmap)!.cgContext
    NSGraphicsContext.saveGraphicsState()
    context.translateBy(x:0, y:CGFloat(height*scale))
    context.scaleBy(x:CGFloat(scale),y:-CGFloat(scale))
    NSGraphicsContext.current = NSGraphicsContext(cgContext:context,flipped:true)
    draw()
    NSGraphicsContext.restoreGraphicsState()
    let file = scale == 1 ? "Mountain.png" : "Mountain@2x.png"
    try bitmap.representation(using:.png,properties:[:])!.write(to:output.appendingPathComponent(file))
}
