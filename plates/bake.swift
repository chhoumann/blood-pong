// Renders one plate: bake <project> <out prefix> left bottom width height pxWidth samples [mode]
import AppKit
import CoreImage
import Metal
import CoreText
import ImageIO
import UniformTypeIdentifiers
setbuf(stdout, nil)
let A = CommandLine.arguments
let dev = MTLCreateSystemDefaultDevice()!, q = dev.makeCommandQueue()!
let opts = MTLCompileOptions(); opts.mathMode = .fast
let lib: MTLLibrary
do { lib = try dev.makeLibrary(source: String(contentsOfFile: A[1] + "/native/cabinet.metal.inc", encoding: .utf8) + String(contentsOfFile: A[1] + "/plates/light.metal", encoding: .utf8), options: opts) } catch { print("\(error)"); exit(1) }
let pipe = try! dev.makeComputePipelineState(function: lib.makeFunction(name: "bake")!)

func gray(_ w: Int, _ h: Int, _ draw: (CGContext) -> Void) -> MTLTexture {
    let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0)!
    c.setFillColor(gray: 0, alpha: 1); c.fill(CGRect(x: 0, y: 0, width: w, height: h)); c.setFillColor(gray: 1, alpha: 1); c.setStrokeColor(gray: 1, alpha: 1)
    draw(c)
    let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .r8Unorm, width: w, height: h, mipmapped: false); d.usage = .shaderRead
    let t = dev.makeTexture(descriptor: d)!; t.replace(region: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0, withBytes: c.data!, bytesPerRow: w); return t
}

// The nameplate, drawn from its construction: even strokes, round bowls, an arched N.
func logoPath(_ c: CGContext, height H: CGFloat, centre: CGPoint) {
    let s = 0.165 * H, gap = 0.20 * H
    let wP = 0.50 * H, wO = 0.98 * H, wN = 0.66 * H, wG = 0.665 * H, total = wP + wO + wN + wG + gap * 3
    var x = centre.x - total / 2; let y = centre.y - H / 2
    c.setLineWidth(s); c.setLineCap(.butt); c.setLineJoin(.miter)
    // P
    let bh = 0.62 * H, r = (bh - s) / 2
    c.fill(CGRect(x: x, y: y, width: s, height: H))
    c.move(to: CGPoint(x: x + s / 2, y: y + H - s / 2)); c.addLine(to: CGPoint(x: x + wP - r - s / 2, y: y + H - s / 2))
    c.addArc(center: CGPoint(x: x + wP - r - s / 2, y: y + H - bh / 2), radius: r, startAngle: .pi / 2, endAngle: -.pi / 2, clockwise: true)
    c.addLine(to: CGPoint(x: x + s / 2, y: y + H - bh + s / 2)); c.strokePath()
    x += wP + gap
    // O, a hair over the cap line as round letters must be
    c.strokeEllipse(in: CGRect(x: x + s / 2, y: y - 0.012 * H + s / 2, width: wO - s, height: H * 1.024 - s))
    x += wO + gap
    // N
    let rn = (wN - s) / 2
    c.move(to: CGPoint(x: x + s / 2, y: y)); c.addLine(to: CGPoint(x: x + s / 2, y: y + H * 1.012 - s / 2 - rn))
    c.addArc(center: CGPoint(x: x + wN / 2, y: y + H * 1.012 - s / 2 - rn), radius: rn, startAngle: .pi, endAngle: 0, clockwise: true)
    c.addLine(to: CGPoint(x: x + wN - s / 2, y: y)); c.strokePath()
    x += wN + gap
    // G: a circle cut plumb just past its middle, a stem up from the cut, and a stub of a spur
    let gr = (H * 1.024 - s) / 2, gc = CGPoint(x: x + s / 2 + gr, y: y + H / 2)
    for (top, right) in [(true, 0.665), (false, 0.650)] {
        c.saveGState(); c.clip(to: CGRect(x: x, y: top ? gc.y : y - H, width: right * H, height: top ? H : gc.y - y + H))
        c.addArc(center: gc, radius: gr, startAngle: top ? 0.7 : .pi, endAngle: top ? .pi : -0.7, clockwise: false); c.strokePath()
        c.restoreGState()
    }
    c.fill(CGRect(x: x + 0.650 * H - s, y: y + 0.06 * H, width: s, height: 0.445 * H))
    c.fill(CGRect(x: x + 0.380 * H, y: y + 0.505 * H - s * 0.95, width: 0.270 * H, height: s * 0.95))
}
let logo = gray(4096, 1126) { c in logoPath(c, height: 1.50 / 2.2 * 1126, centre: CGPoint(x: 2048, y: (7.30 - 6.2) / 2.2 * 1126)) }

func text(_ c: CGContext, _ s: String, _ font: String, _ size: CGFloat, _ at: CGPoint, _ anchor: CGFloat, track: CGFloat = 0, tall: CGFloat = 1) {
    var m = CGAffineTransform(scaleX: 1, y: tall)
    let f = CTFontCreateWithName(font as CFString, size, &m)
    let l = CTLineCreateWithAttributedString(NSAttributedString(string: s, attributes: [.font: f, .kern: track, .foregroundColor: NSColor.white]))
    let w = CTLineGetTypographicBounds(l, nil, nil, nil) - Double(track)
    c.textPosition = CGPoint(x: at.x - CGFloat(w) * anchor, y: at.y); CTLineDraw(l, c)
}
// The plate: 16 by 5 inches of slope, y running down the slope.
let PX: CGFloat = 384
let ink = gray(6144, 1920) { c in
    func at(_ x: CGFloat, _ along: CGFloat) -> CGPoint { CGPoint(x: (x + 8) * PX, y: 1920 - along * PX) }
    text(c, "PLAYER 1", "DINCondensed-Bold", 0.60 * PX, at(-5.15, 1.58), 0.5, track: 5, tall: 1.22)
    text(c, "PLAYER 2", "DINCondensed-Bold", 0.60 * PX, at(5.15, 1.58), 0.5, track: 5, tall: 1.22)
    let g = "HelveticaNeue-Medium"
    for (i, line) in ["Press Space To Serve", "The Machine Takes The Knob You Leave", "Avoid Missing Ball For High Score"].enumerated() {
        text(c, line, g, 0.285 * PX, at(-2.75, 2.05 + 0.47 * CGFloat(i)), 0, track: 4, tall: 1.12)
    }
    text(c, "W S or Mouse", g, 0.25 * PX, at(-5.15, 4.05), 0.5, track: 3, tall: 1.12)
    text(c, "\u{2191} \u{2193}", g, 0.30 * PX, at(5.15, 4.05), 0.5, track: 3, tall: 1.12)
}

struct Cam { var frame: SIMD4<Float>; var size: SIMD2<UInt32>; var origin: SIMD2<UInt32>; var sample: UInt32; var count: UInt32; var seed: UInt32; var mode: UInt32 }
let fr = SIMD4<Float>(Float(A[3])!, Float(A[4])!, Float(A[5])!, Float(A[6])!), W = Int(A[7])!, H = Int((Float(W) * fr.w / fr.z).rounded()), spp = Int(A[8])!
let mode = A.count > 9 ? UInt32(A[9])! : 0, ex = A.count > 10 ? Float(A[10])! : 1
let td = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba32Float, width: W, height: H, mipmapped: false); td.usage = [.shaderRead, .shaderWrite]; td.storageMode = .shared
let acc = dev.makeTexture(descriptor: td)!
var zero = [Float](repeating: 0, count: W * H * 4); acc.replace(region: MTLRegionMake2D(0, 0, W, H), mipmapLevel: 0, withBytes: &zero, bytesPerRow: W * 16)
let t0 = Date(), tile = 512; var s = 0
while s < spp {
    let n = min(4, spp - s)
    for ty in stride(from: 0, to: H, by: tile) { for tx in stride(from: 0, to: W, by: tile) {
        autoreleasepool {
            let cb = q.makeCommandBuffer()!, e = cb.makeComputeCommandEncoder()!
            var cam = Cam(frame: fr, size: [UInt32(W), UInt32(H)], origin: [UInt32(tx), UInt32(ty)], sample: UInt32(s), count: UInt32(n), seed: 77, mode: mode)
            e.setComputePipelineState(pipe); e.setTexture(acc, index: 0); e.setTexture(logo, index: 1); e.setTexture(ink, index: 2)
            e.setBytes(&cam, length: MemoryLayout<Cam>.stride, index: 0)
            e.dispatchThreads(MTLSize(width: min(tile, W - tx), height: min(tile, H - ty), depth: 1), threadsPerThreadgroup: MTLSize(width: 16, height: 16, depth: 1))
            e.endEncoding(); cb.commit(); cb.waitUntilCompleted(); usleep(2000); if let er = cb.error { print("gpu", er); exit(1) }
        }
    } }
    s += n
}
print("\(W)x\(H) \(spp)spp \(String(format: "%.1f", -t0.timeIntervalSinceNow))s")
acc.getBytes(&zero, bytesPerRow: W * 16, from: MTLRegionMake2D(0, 0, W, H), mipmapLevel: 0)
var out = [UInt8](repeating: 255, count: W * H * 4)
func enc(_ x: Float) -> Float { let c = max(0, min(1, x)); return c <= 0.0031308 ? 12.92 * c : 1.055 * pow(c, 1 / 2.4) - 0.055 }
func tone(_ v: Float) -> Float { let x = v * 0.62; return mode == 0 ? x * (2.51 * x + 0.055) / (x * (2.43 * x + 0.59) + 0.14) : x / 0.62 }
var lin = [Float](repeating: 0, count: W * H * 3)
for i in 0..<W * H { let n = max(zero[i * 4 + 3], 1); for k in 0..<3 { let v = zero[i * 4 + k] / n; lin[i * 3 + k] = v; out[i * 4 + k] = UInt8(enc(tone(v * ex)) * 255 + 0.5) } }
let wantRaw = ProcessInfo.processInfo.environment["RAW"] != nil
if wantRaw { FileManager.default.createFile(atPath: A[2] + ".f32", contents: lin.withUnsafeBytes { Data($0) }) }
let cg = CGContext(data: &out, width: W, height: H, bitsPerComponent: 8, bytesPerRow: W * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!.makeImage()!
let d = CGImageDestinationCreateWithURL(URL(fileURLWithPath: A[2] + ".png") as CFURL, UTType.png.identifier as CFString, 1, nil)!; CGImageDestinationAddImage(d, cg, nil); CGImageDestinationFinalize(d)

// What the game loads: radiance up to 4, as its 2.4th root, in ten bits. The three colours are stacked
// as one grey picture, because the codec would halve the sharpness of anything it sees as colour.
if mode == 0 {
    var deep = [UInt16](repeating: 0, count: W * H * 3)
    for k in 0..<3 { for i in 0..<W * H { deep[k * W * H + i] = UInt16(pow(min(max(lin[i * 3 + k], 0), 4) / 4, 1 / 2.4) * 65535 + 0.5) } }
    let grey = CGColorSpace(name: CGColorSpace.genericGrayGamma2_2)!
    let im = CGContext(data: &deep, width: W, height: H * 3, bitsPerComponent: 16, bytesPerRow: W * 2, space: grey, bitmapInfo: CGImageAlphaInfo.none.rawValue | CGBitmapInfo.byteOrder16Little.rawValue)!.makeImage()!
    let ci = CIContext(options: [.workingColorSpace: NSNull(), .outputColorSpace: NSNull()])
    let data = try! ci.heif10Representation(of: CIImage(cgImage: im, options: [.colorSpace: NSNull()]), colorSpace: grey, options: [kCGImageDestinationLossyCompressionQuality as CIImageRepresentationOption: 0.9])
    try! data.write(to: URL(fileURLWithPath: A[2] + ".heic"))
}
