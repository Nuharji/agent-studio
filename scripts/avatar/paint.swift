import AppKit
// paint.swift in.png out.png ops.json — einfache Übermal-Operationen in Bildkoordinaten (Ursprung oben links)
// ops: {"sample":[x,y]} | {"fill":[x0,y0,x1,y1], "feather":f, "color":[r,g,b] oder "sampleAt":[x,y]}
//      {"curve":[[x,y],[cx,cy],[x,y], ...], "color":[r,g,b], "width":w}
let a = CommandLine.arguments
let src = NSImage(contentsOfFile: a[1])!.cgImage(forProposedRect: nil, context: nil, hints: nil)!
let w = src.width, h = src.height
let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(),
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
ctx.draw(src, in: CGRect(x: 0, y: 0, width: w, height: h))
let data = ctx.data!.assumingMemoryBound(to: UInt8.self)
func pixel(_ x: Int, _ y: Int) -> [CGFloat] {
    var s = [CGFloat](repeating: 0, count: 3)
    for dy in -3...3 { for dx in -3...3 { let i = ((y + dy) * w + (x + dx)) * 4; for c in 0..<3 { s[c] += CGFloat(data[i + c]) / 255 / 49 } } }
    return s
}
func Y(_ y: CGFloat) -> CGFloat { CGFloat(h) - y }
let ops = try! JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: a[3]))) as! [[String: Any]]
for op in ops {
    if let s = op["sample"] as? [Int] { print("Farbe bei \(s): \(pixel(s[0], s[1]).map { String(format: "%.3f", $0) })"); continue }
    var col = (op["color"] as? [Double])?.map { CGFloat($0) } ?? [0, 0, 0]
    if let at = op["sampleAt"] as? [Int] { col = pixel(at[0], at[1]) }
    if let r = (op["fill"] as? [Double])?.map({ CGFloat($0) }) {
        let feather = CGFloat(op["feather"] as? Double ?? 0)
        let steps = max(1, Int(feather))
        for i in 0..<steps {
            let f = CGFloat(i + 1) / CGFloat(steps)
            let inset = feather * (1 - f)
            ctx.setFillColor(red: col[0], green: col[1], blue: col[2], alpha: steps == 1 ? 1 : 1.0 / CGFloat(steps) * 2.2)
            ctx.fillEllipse(in: CGRect(x: r[0] - feather + inset * 2, y: Y(r[3]) - feather + inset * 2,
                                       width: r[2] - r[0] + 2 * feather - inset * 4, height: r[3] - r[1] + 2 * feather - inset * 4))
        }
        ctx.setFillColor(red: col[0], green: col[1], blue: col[2], alpha: 1)
        ctx.fillEllipse(in: CGRect(x: r[0], y: Y(r[3]), width: r[2] - r[0], height: r[3] - r[1]))
    }
    if let pts = op["curve"] as? [[Double]] {
        ctx.setStrokeColor(red: col[0], green: col[1], blue: col[2], alpha: 1)
        ctx.setLineWidth(CGFloat(op["width"] as? Double ?? 4)); ctx.setLineCap(.round); ctx.setLineJoin(.round)
        let p = pts.map { CGPoint(x: $0[0], y: Y($0[1])) }
        ctx.move(to: p[0])
        var i = 1
        while i + 1 < p.count { ctx.addQuadCurve(to: p[i + 1], control: p[i]); i += 2 }
        ctx.strokePath()
    }
    if let pts = op["poly"] as? [[Double]] {
        ctx.setFillColor(red: col[0], green: col[1], blue: col[2], alpha: 1)
        let p = pts.map { CGPoint(x: $0[0], y: Y($0[1])) }
        ctx.move(to: p[0]); p.dropFirst().forEach { ctx.addLine(to: $0) }; ctx.closePath(); ctx.fillPath()
    }
}
try! NSBitmapImageRep(cgImage: ctx.makeImage()!).representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: a[2]))
