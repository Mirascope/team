// Run from the repository root with swift Scripts/render-brand.swift.
// The original frog, lockup and typeface come from the Mirascope website.
import AppKit
import CoreText

let fm = FileManager.default
let purple = CGColor(srgbRed: 99/255, green: 102/255, blue: 241/255, alpha: 1)
let white = CGColor(gray: 1, alpha: 1)
let space = CGColorSpace(name: CGColorSpace.sRGB)!
let svg = try String(contentsOfFile: "Brand/Frog.svg", encoding: .utf8)
let frog = CGMutablePath()
// The master is a pair of closed cubic paths, including the eye.
let path = svg.components(separatedBy: " d=\"")[1].components(separatedBy: "\"")[0]
for part in path.split(separator: "Z") {
    let curves = part.dropFirst().split(separator: "C")
    let start = curves[0].split(separator: " ").map { CGFloat(Double($0)!) }
    frog.move(to: CGPoint(x: start[0], y: start[1]))
    for curve in curves.dropFirst() {
        let p = curve.split(separator: " ").map { CGFloat(Double($0)!) }
        frog.addCurve(to: CGPoint(x: p[4], y: p[5]),
                      control1: CGPoint(x: p[0], y: p[1]), control2: CGPoint(x: p[2], y: p[3]))
    }
    frog.closeSubpath()
}
func draw(_ w: Int, _ h: Int, opaque: Bool = false, _ body: (CGContext) -> Void) -> CGImage {
    let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
        space: space, bitmapInfo: (opaque ? CGImageAlphaInfo.noneSkipLast : .premultipliedLast).rawValue)!
    ctx.translateBy(x: 0, y: CGFloat(h))
    ctx.scaleBy(x: 1, y: -1)
    body(ctx)
    return ctx.makeImage()!
}
func mark(_ c: CGContext, store: Bool, color: CGColor) {
    c.saveGState()
    c.setFillColor(color)
    if store {
        c.setStrokeColor(color)
        c.setLineWidth(48)
        c.setLineJoin(.round)
        c.move(to: CGPoint(x: 373, y: 323))
        c.addLine(to: CGPoint(x: 373, y: 286))
        c.addCurve(to: CGPoint(x: 651, y: 286), control1: CGPoint(x: 373, y: 101), control2: CGPoint(x: 651, y: 101))
        c.addLine(to: CGPoint(x: 651, y: 323))
        c.strokePath()
        c.move(to: CGPoint(x: 292, y: 323))
        c.addLine(to: CGPoint(x: 732, y: 323))
        c.addQuadCurve(to: CGPoint(x: 794, y: 383), control: CGPoint(x: 789, y: 323))
        c.addLine(to: CGPoint(x: 829, y: 757))
        c.addQuadCurve(to: CGPoint(x: 745, y: 849), control: CGPoint(x: 838, y: 849))
        c.addLine(to: CGPoint(x: 279, y: 849))
        c.addQuadCurve(to: CGPoint(x: 195, y: 757), control: CGPoint(x: 186, y: 849))
        c.addLine(to: CGPoint(x: 230, y: 383))
        c.addQuadCurve(to: CGPoint(x: 292, y: 323), control: CGPoint(x: 235, y: 323))
        c.closePath()
        c.strokePath()
        c.translateBy(x: 182, y: 271)
        c.scaleBy(x: 0.67, y: 0.67)
    }
    c.addPath(frog)
    c.fillPath()
    c.restoreGState()
}
func save(_ image: CGImage, _ file: String) throws {
    let rep = NSBitmapImageRep(cgImage: image)
    try rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: file))
}
func catalog(_ folder: String, _ images: [[String: String]]? = nil) throws {
    try fm.createDirectory(atPath: folder, withIntermediateDirectories: true)
    var info: [String: Any] = ["info": ["author": "xcode", "version": 1] as [String: Any]]
    info["images"] = images
    try JSONSerialization.data(withJSONObject: info, options: [.prettyPrinted, .sortedKeys])
        .write(to: URL(fileURLWithPath: folder + "/Contents.json"))
}
let fontURL = URL(fileURLWithPath: "Brand/Williams-Handwriting-Regular-v1.ttf")
let font = CTFontCreateWithGraphicsFont(CGFont(CGDataProvider(url: fontURL as CFURL)!)!, 220, nil, nil)
let text = NSAttributedString(string: "MiraStore", attributes: [.font: font, .foregroundColor: NSColor(cgColor: purple)!])
let line = CTLineCreateWithAttributedString(text)
let bounds = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
let ratio = 163 / bounds.height
let storeLockup = draw(Int(276 + bounds.width * ratio) + 6, 262) { ctx in
    ctx.saveGState()
    ctx.translateBy(x: -32, y: -31)
    ctx.scaleBy(x: 0.32, y: 0.32)
    mark(ctx, store: true, color: purple)
    ctx.restoreGState()
    ctx.translateBy(x: 276 - bounds.minX * ratio, y: 222 + bounds.minY * ratio)
    ctx.scaleBy(x: ratio, y: -ratio)
    CTLineDraw(line, ctx)
}
var artwork: [(CGImage, CGImage)] = []
for (dir, name) in [("Team","Mirascope"), ("Installer","MiraStore")] {
    let store = name == "MiraStore"
    let root = dir + "/Assets.xcassets"
    let icons = root + "/AppIcon.appiconset"
    let lockup = root + "/" + name + "Wordmark.imageset"
    try catalog(root)
    try catalog(icons, [["idiom":"universal","platform":"ios","size":"1024x1024","filename":"AppIcon.png"]])
    try catalog(lockup, [["idiom":"universal","scale":"1x","filename":name+".png"]])
    let icon = draw(1024,1024,opaque: true) { c in
        c.setFillColor(purple)
        c.fill(CGRect(x: 0, y: 0, width: 1024, height: 1024))
        mark(c, store: store, color: white)
    }
    try save(icon, icons + "/AppIcon.png")
    if store { try save(storeLockup, lockup + "/MiraStore.png") }
    artwork.append((icon, CGImage(pngDataProviderSource: CGDataProvider(url: URL(fileURLWithPath: lockup + "/" + name + ".png") as CFURL)!, decode: nil, shouldInterpolate: true, intent: .defaultIntent)!))
}
let proof = draw(1200, 504, opaque: true) { c in
    c.setFillColor(white)
    c.fill(CGRect(x: 0, y: 0, width: 1200, height: 504))
    c.interpolationQuality = .high
    for (i, pair) in artwork.enumerated() {
        c.saveGState()
        c.translateBy(x: i == 0 ? 300 : 900, y: 282)
        c.scaleBy(x: 1, y: -1)
        let rect = CGRect(x: -114, y: 0, width: 228, height: 228)
        c.saveGState()
        c.addPath(CGPath(roundedRect: rect, cornerWidth: 52, cornerHeight: 52, transform: nil))
        c.clip()
        c.draw(pair.0, in: rect)
        c.restoreGState()
        let w = CGFloat(pair.1.width) * 0.32
        c.draw(pair.1, in: CGRect(x: -w/2, y: -149, width: w, height: 84))
        c.restoreGState()
    }
}
try fm.createDirectory(atPath: ".build", withIntermediateDirectories: true)
try save(proof, ".build/Brand.png")
