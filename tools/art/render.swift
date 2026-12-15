// Otoni — procedural 3D art renderer ("sage & mint pebbles" style)
// ================================================================
//
// Builds every Otoni art asset procedurally in SceneKit and renders it offscreen
// (Metal) to a transparent PNG. Look: soft, matte, slightly textured clay /
// stone objects, very diffuse top-left studio light, a gentle warm contact
// shadow, calm sage / mint / dusty-blue palette (designed to sit on #F9F3EE).
// Nothing is hand-painted and nothing is random: re-running reproduces the
// same pixels.
//
// Usage (from the repo root):
//
//     swift tools/art/render.swift                  # render everything
//     swift tools/art/render.swift orb hero         # render a subset
//     swift tools/art/render.swift --ss 1 orb       # fast draft (no supersampling)
//     swift tools/art/render.swift --contact /path/contact.png   # also write a contact sheet
//
// Output: Apps/Shared/Art/art-*.png (+ art-phone.json)
// (art-appicon.png is NOT rendered here; it is made from a supplied image.)
//
// Pipeline
// --------
// * Each asset builds a `Shot`: scene, camera and the `subject` node holding
//   every object (used to fit shadow frusta).
// * Geometry: superellipsoid "pebble" meshes (optional egg taper, organic
//   wobble and a displacement hook used for the debossed check), extruded
//   SCNShapes with rounded chamfers, swept tubes.
// * Materials: physically based, roughness ~0.85–0.95, plus a fine procedural
//   normal map (GameplayKit Perlin noise → SpriteKit normal map) for the
//   tactile clay grain.
// * Light: procedural warm studio environment (lightingEnvironment) + a soft
//   top-left key and a small dome of shadow-casting fill lights, so objects
//   shadow each other softly (cheap ambient occlusion).
// * Contact shadow: SceneKit cannot write shadows onto a transparent
//   background, so we render extra "floor passes": the objects are made
//   invisible (they still write depth and cast shadows), a white Lambert floor
//   is lit by one directional light per pass, and the darkening of the floor
//   becomes shadow coverage. Several light directions are averaged → a soft,
//   contact-hardening shadow, tinted warm and composited under the objects.
// * Beauty pass is rendered at `ss`× size with 4× MSAA and box-downsampled in
//   linear light; output PNGs are sRGB, un-premultiplied RGBA.

import AppKit
import SceneKit
import Metal
import simd
import GameplayKit
import SpriteKit

// MARK: - Configuration ------------------------------------------------------

let fm = FileManager.default
let repoRoot = fm.currentDirectoryPath
let outDir = repoRoot + "/Apps/Shared/Art"

var supersample = 2
var contactPath: String? = nil
var requested: [String] = []
do {
    var it = CommandLine.arguments.dropFirst().makeIterator()
    while let a = it.next() {
        switch a {
        case "--ss": supersample = Int(it.next() ?? "2") ?? 2
        case "--contact": contactPath = it.next()
        default: requested.append(a)
        }
    }
}

guard let device = MTLCreateSystemDefaultDevice() else { fatalError("No Metal device") }
let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!

// MARK: - Palette ----------------------------------------------------------------

func hex(_ h: UInt32, _ a: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat((h >> 16) & 255) / 255, green: CGFloat((h >> 8) & 255) / 255, blue: CGFloat(h & 255) / 255, alpha: a)
}

enum Palette {
    static let cream = hex(0xF9F3EE)      // page background (not rendered)
    static let sage = hex(0x8C9D79)
    static let sageDeep = hex(0x6F8060)
    static let mint = hex(0xC6D8BC)
    static let blue = hex(0x92A5B9)
    static let blueDeep = hex(0x6F86A0)
    static let shadow = hex(0xA39A8F)
    static let ink = hex(0x2F3A2F)
    /// Colour of the contact shadow (a deeper version of the warm shadow tone,
    /// so moderate alpha reads like the reference on cream).
    static let contact = hex(0x6B6157)
}

// MARK: - Small math helpers ----------------------------------------------------

typealias V3 = SIMD3<Float>

func v3(_ x: Float, _ y: Float, _ z: Float) -> SCNVector3 { SCNVector3(CGFloat(x), CGFloat(y), CGFloat(z)) }
func scn(_ v: V3) -> SCNVector3 { SCNVector3(CGFloat(v.x), CGFloat(v.y), CGFloat(v.z)) }
func deg(_ d: Float) -> CGFloat { CGFloat(d * .pi / 180) }

func smoothstep(_ e0: Float, _ e1: Float, _ x: Float) -> Float {
    let t = min(max((x - e0) / (e1 - e0), 0), 1)
    return t * t * (3 - 2 * t)
}
func sgnpow(_ x: Float, _ p: Float) -> Float { (x < 0 ? -1 : 1) * pow(abs(x), p) }

func toSRGB(_ x: Float) -> Float {
    let c = min(max(x, 0), 1)
    return c <= 0.0031308 ? c * 12.92 : 1.055 * pow(c, 1 / 2.4) - 0.055
}
/// sRGB byte → linear lookup table.
let srgbToLinear: [Float] = (0..<256).map { i in
    let c = Float(i) / 255
    return c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
}

// MARK: - CoreGraphics helpers -----------------------------------------------------

func makeImage(_ w: Int, _ h: Int, _ draw: (CGContext) -> Void) -> CGImage {
    let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: sRGB,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.interpolationQuality = .high
    draw(ctx)
    return ctx.makeImage()!
}
func cgc(_ c: NSColor) -> CGColor { c.usingColorSpace(.sRGB)!.cgColor }

// MARK: - Procedural textures ---------------------------------------------------------

/// Fine clay grain: seamless Perlin noise turned into a tangent-space normal map.
func grainNormalMap(frequency: Double, seed: Int32, smoothness: CGFloat = 0.3) -> CGImage {
    let src = GKPerlinNoiseSource(frequency: frequency, octaveCount: 5, persistence: 0.5, lacunarity: 2.2, seed: seed)
    let map = GKNoiseMap(GKNoise(src), size: vector_double2(1, 1), origin: vector_double2(0, 0),
                         sampleCount: vector_int2(1024, 1024), seamless: true)
    return SKTexture(noiseMap: map).generatingNormalMap(withSmoothness: smoothness, contrast: 1).cgImage()
}
let clayGrain = grainNormalMap(frequency: 18, seed: 11)

/// Normal map from a height image drawn with CoreGraphics (white = high).
func normalMap(_ w: Int, _ h: Int, smoothness: CGFloat = 0.5, contrast: CGFloat = 1, _ draw: (CGContext) -> Void) -> CGImage {
    let height = makeImage(w, h, draw)
    return SKTexture(cgImage: height).generatingNormalMap(withSmoothness: smoothness, contrast: contrast).cgImage()
}

// MARK: - Materials ---------------------------------------------------------------

/// Matte clay. `grainScale` = texture repeats (u, v) of the grain normal map.
func clay(_ color: NSColor, rough: CGFloat = 0.9, grain: CGFloat = 0.22, grainScale: (CGFloat, CGFloat) = (5, 3)) -> SCNMaterial {
    let m = SCNMaterial()
    m.lightingModel = .physicallyBased
    m.diffuse.contents = color
    m.roughness.contents = NSNumber(value: Double(rough))
    m.metalness.contents = NSNumber(value: 0)
    if grain > 0 {
        m.normal.contents = clayGrain
        m.normal.intensity = grain
        m.normal.wrapS = .repeat
        m.normal.wrapT = .repeat
        m.normal.contentsTransform = SCNMatrix4MakeScale(grainScale.0, grainScale.1, 1)
    }
    return m
}

/// Pure black, unlit (the phone screen the UI overlays content on).
func pureBlack() -> SCNMaterial {
    let m = SCNMaterial()
    m.lightingModel = .constant
    m.diffuse.contents = NSColor.black
    return m
}

// MARK: - Geometry ------------------------------------------------------------------

/// A pebble: superellipsoid with optional egg taper, flattened base and a
/// low-frequency organic wobble. `displace(p)` (local position) returns how far
/// to push the surface down (−y) — used for the debossed check mark.
struct PebbleSpec {
    var rx: Float, ry: Float, rz: Float
    var n: Float = 2.2          // horizontal squareness (2 = ellipse)
    var m: Float = 2.2          // vertical squareness (higher = flatter top/bottom)
    var egg: Float = 0          // > 0 makes the +x end fuller
    var sag: Float = 0.15       // flattens the underside
    var wobble: Float = 0.012
    var seed: Float = 0
    var segments: Int = 256
    var displace: ((V3) -> Float)? = nil
}

func pebbleGeometry(_ s: PebbleSpec) -> SCNGeometry {
    let nu = s.segments, nv = s.segments / 2
    var P = [V3](), uv = [CGPoint]()
    P.reserveCapacity((nu + 1) * (nv + 1))
    for j in 0...nv {
        let th = -Float.pi / 2 + Float.pi * Float(j) / Float(nv)
        for i in 0...nu {
            let ph = 2 * Float.pi * Float(i) / Float(nu)
            let c = sgnpow(cos(th), 2 / s.m), sn = sgnpow(sin(th), 2 / s.m)
            var x = s.rx * c * sgnpow(cos(ph), 2 / s.n)
            var y = s.ry * sn
            var z = s.rz * c * sgnpow(sin(ph), 2 / s.n)
            let k = 1 + s.egg * x / s.rx
            y *= k; z *= k
            if y < 0 { y *= 1 - s.sag }
            let w = 1 + s.wobble * (sin(2 * ph + s.seed) * cos(th) + 0.6 * sin(3 * ph + 1.7 * s.seed) * cos(th) * cos(th)
                                    + 0.5 * sin(2 * th + s.seed * 0.7))
            x *= w; z *= w; y *= 1 + 0.5 * (w - 1)
            if let d = s.displace { y -= d(V3(x, y, z)) }
            P.append(V3(x, y, z))
            uv.append(CGPoint(x: CGFloat(i) / CGFloat(nu), y: CGFloat(j) / CGFloat(nv)))
        }
    }
    let r = nu + 1
    var idx = [Int32](), N = [V3](repeating: .zero, count: P.count)
    idx.reserveCapacity(nu * nv * 6)
    for j in 0..<nv {
        for i in 0..<nu {
            let a = j * r + i, b = a + 1, c = a + r, d = c + 1
            for (t0, t1, t2) in [(a, c, b), (b, c, d)] {
                let fn = simd_cross(P[t1] - P[t0], P[t2] - P[t0])
                N[t0] += fn; N[t1] += fn; N[t2] += fn
                idx += [Int32(t0), Int32(t1), Int32(t2)]
            }
        }
    }
    for j in 0...nv { let sum = N[j * r] + N[j * r + nu]; N[j * r] = sum; N[j * r + nu] = sum }   // weld seam
    let top = (0...nu).reduce(V3.zero) { $0 + N[nv * r + $1] }, bot = (0...nu).reduce(V3.zero) { $0 + N[$1] }
    for i in 0...nu { N[nv * r + i] = top; N[i] = bot }                                          // weld poles
    return SCNGeometry(sources: [SCNGeometrySource(vertices: P.map(scn)),
                                 SCNGeometrySource(normals: N.map { scn(simd_normalize($0)) }),
                                 SCNGeometrySource(textureCoordinates: uv)],
                       elements: [SCNGeometryElement(indices: idx, primitiveType: .triangles)])
}

/// Lowest point of a pebble below its centre (for resting it on y = 0).
func pebbleBottom(_ s: PebbleSpec) -> Float { s.ry * (1 - s.sag) * (1 + s.wobble) }

func pebble(_ s: PebbleSpec, _ color: NSColor, grainScale: (CGFloat, CGFloat) = (9, 4.5)) -> SCNNode {
    let g = pebbleGeometry(s)
    g.materials = [clay(color, grainScale: grainScale)]
    return SCNNode(geometry: g)
}

func bez(_ p: CGPath, flatness: CGFloat = 0.002) -> NSBezierPath {
    let b = NSBezierPath(cgPath: p)
    b.flatness = flatness
    return b
}

func roundedRectPath(_ w: CGFloat, _ h: CGFloat, _ r: CGFloat) -> CGPath {
    CGPath(roundedRect: CGRect(x: -w / 2, y: -h / 2, width: w, height: h), cornerWidth: r, cornerHeight: r, transform: nil)
}

/// Quarter-circle chamfer profile (soft rounded edges on extrusions).
let roundProfile: NSBezierPath = {
    let p = NSBezierPath()
    p.move(to: CGPoint(x: 0, y: 1))
    p.curve(to: CGPoint(x: 1, y: 0), controlPoint1: CGPoint(x: 0.552, y: 1), controlPoint2: CGPoint(x: 1, y: 0.552))
    p.flatness = 0.002
    return p
}()

/// Extruded shape with rounded edges, centred on z = 0.
/// Elements: front, back, sides, front chamfer, back chamfer.
func slab(_ path: CGPath, depth: CGFloat, chamfer: CGFloat) -> SCNShape {
    let s = SCNShape(path: bez(path), extrusionDepth: depth)
    s.chamferRadius = chamfer
    s.chamferProfile = roundProfile
    s.chamferMode = .both
    return s
}

/// Tube swept along a polyline (parallel-transport frames).
func tube(_ pts: [V3], sides: Int = 32, radius: (Float) -> Float) -> SCNGeometry {
    let n = pts.count
    var verts: [SCNVector3] = [], norms: [SCNVector3] = [], uvs: [CGPoint] = [], idx: [Int32] = []
    let tangents: [V3] = (0..<n).map { i in simd_normalize(pts[min(i + 1, n - 1)] - pts[max(i - 1, 0)]) }
    let t0 = tangents[0]
    var nrm = simd_normalize(simd_cross(t0, abs(t0.y) < 0.9 ? V3(0, 1, 0) : V3(1, 0, 0)))
    for i in 0..<n {
        if i > 0 { nrm = simd_normalize(simd_quatf(from: tangents[i - 1], to: tangents[i]).act(nrm)) }
        let bin = simd_cross(tangents[i], nrm)
        let u = Float(i) / Float(n - 1)
        let r = radius(u)
        for j in 0...sides {
            let a = Float(j) / Float(sides) * 2 * .pi
            let d = nrm * cos(a) + bin * sin(a)
            verts.append(scn(pts[i] + d * r))
            norms.append(scn(d))
            uvs.append(CGPoint(x: CGFloat(u) * 4, y: CGFloat(j) / CGFloat(sides)))
        }
    }
    let ring = sides + 1
    for i in 0..<(n - 1) {
        for j in 0..<sides {
            let a = Int32(i * ring + j), b = Int32(i * ring + j + 1), c = Int32((i + 1) * ring + j), d = Int32((i + 1) * ring + j + 1)
            idx += [a, b, c, b, d, c]
        }
    }
    return SCNGeometry(sources: [SCNGeometrySource(vertices: verts), SCNGeometrySource(normals: norms),
                                 SCNGeometrySource(textureCoordinates: uvs)],
                       elements: [SCNGeometryElement(indices: idx, primitiveType: .triangles)])
}

// MARK: - Studio -----------------------------------------------------------------------

/// Soft box in the environment (direction towards the light, linear colour).
struct SoftBox { var dir: V3; var color: V3; var halfW: Float; var halfH: Float; var soft: Float = 0.5 }

/// Equirectangular float HDRI. SceneKit samples pixel (u,v) along
/// phi = (u-0.5)*2π, theta = v*π → d = (-sinθ cosφ, cosθ, -sinθ sinφ),
/// so soft-box directions are plain world directions (+Z = towards camera).
func makeEnvironment(width: Int = 512, boxes: [SoftBox], top: V3, horizon: V3, bottom: V3) -> CGImage {
    let w = width, h = width / 2
    var px = [Float](repeating: 1, count: w * h * 4)
    let frames: [(V3, V3, V3)] = boxes.map { b in
        let L = simd_normalize(b.dir)
        let ref: V3 = abs(L.y) > 0.95 ? V3(0, 0, 1) : V3(0, 1, 0)
        let T = simd_normalize(simd_cross(ref, L))
        return (L, T, simd_cross(L, T))
    }
    px.withUnsafeMutableBufferPointer { buf in
        for j in 0..<h {
            let theta = (Float(j) + 0.5) / Float(h) * .pi
            for i in 0..<w {
                let phi = ((Float(i) + 0.5) / Float(w) - 0.5) * 2 * .pi
                let d = V3(-sin(theta) * cos(phi), cos(theta), -sin(theta) * sin(phi))
                var c = d.y >= 0 ? simd_mix(horizon, top, V3(repeating: pow(d.y, 0.6)))
                                 : simd_mix(horizon, bottom, V3(repeating: pow(-d.y, 0.4)))
                for (k, b) in boxes.enumerated() {
                    let (L, T, B) = frames[k]
                    let cs = simd_dot(d, L)
                    if cs <= 0.05 { continue }
                    let x = abs(simd_dot(d, T) / cs), y = abs(simd_dot(d, B) / cs)
                    c += b.color * ((1 - smoothstep(b.halfW * (1 - b.soft), b.halfW, x)) * (1 - smoothstep(b.halfH * (1 - b.soft), b.halfH, y)))
                }
                let o = (j * w + i) * 4
                buf[o] = c.x; buf[o + 1] = c.y; buf[o + 2] = c.z
            }
        }
    }
    let provider = CGDataProvider(data: px.withUnsafeBytes { Data($0) } as CFData)!
    return CGImage(width: w, height: h, bitsPerComponent: 32, bitsPerPixel: 128, bytesPerRow: w * 16,
                   space: CGColorSpace(name: CGColorSpace.extendedLinearSRGB)!,
                   bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue | CGBitmapInfo.floatComponents.rawValue | CGBitmapInfo.byteOrder32Little.rawValue),
                   provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)!
}

/// Warm, low-contrast studio: big soft top-left window, bright warm ceiling,
/// cream walls and a warm taupe floor bounce.
let softEnv = makeEnvironment(
    boxes: [
        SoftBox(dir: V3(-0.6, 0.8, 0.5), color: V3(1.6, 1.5, 1.4), halfW: 1.1, halfH: 0.8, soft: 0.8),
        SoftBox(dir: V3(0.3, 0.5, 0.9), color: V3(0.35, 0.34, 0.33), halfW: 0.9, halfH: 0.6, soft: 0.8),
    ],
    top: V3(0.95, 0.94, 0.92), horizon: V3(0.72, 0.70, 0.67), bottom: V3(0.34, 0.31, 0.28))

/// Contact-shadow settings for the floor passes.
struct ShadowSpec {
    var enabled = true
    var opacity: Float = 0.5
    var floorY: CGFloat = 0
    /// Soft cast-shadow direction (towards the light) and its share.
    var key = V3(-0.45, 1.0, 0.35)
    var keyWeight: Float = 0.25
    /// Dome of near-vertical lights (golden spiral between these elevations)
    /// → ambient-occlusion-like, contact-hardening shadow.
    var domeMinElevation: Float = 48
    var domeCount = 28
    var radius: CGFloat = 14
}

struct Shot {
    let scene: SCNScene
    let camera: SCNNode
    let subject: SCNNode
    var shadow = ShadowSpec()
}

func newScene(envIntensity: CGFloat = 0.42) -> SCNScene {
    let s = SCNScene()
    s.background.contents = NSColor.clear
    s.lightingEnvironment.contents = softEnv
    s.lightingEnvironment.intensity = envIntensity
    return s
}

/// Directional light whose shadow frustum is fitted around `subject`.
func directional(_ dir: V3, color: NSColor, intensity: CGFloat, shadows: Bool, radius: CGFloat, subject: SCNNode) -> SCNNode {
    let l = SCNLight()
    l.type = .directional
    l.color = color
    l.intensity = intensity
    if shadows {
        l.castsShadow = true
        l.shadowMode = .forward
        l.shadowColor = NSColor(white: 0, alpha: 1)
        l.shadowRadius = radius
        l.shadowSampleCount = 32
        l.shadowMapSize = CGSize(width: 4096, height: 4096)
        l.shadowBias = 0.02
        l.automaticallyAdjustsShadowProjection = false
    }
    let (c, r) = subject.boundingSphere
    let center = subject.simdConvertPosition(V3(Float(c.x), Float(c.y), Float(c.z)), to: nil)
    let rad = Float(r) * 1.25 + 0.5
    l.orthographicScale = CGFloat(rad * 1.6)
    l.zNear = 0.1
    l.zFar = CGFloat(rad * 6 + 20)
    let n = SCNNode()
    n.light = l
    n.simdPosition = center + simd_normalize(dir) * (rad * 2 + 8)
    n.simdLook(at: center)
    return n
}

/// The shared soft lighting rig: warm top-left key, faint neutral fill dome.
/// `rim` adds back lights (used for the "listening" pebble).
func softRig(_ s: SCNScene, subject: SCNNode, key: CGFloat = 760, dome: CGFloat = 55, rim: (NSColor, CGFloat)? = nil) {
    s.rootNode.addChildNode(directional(V3(-0.65, 1.0, 0.6), color: hex(0xFFFAF4), intensity: key, shadows: true, radius: 18, subject: subject))
    for k in 0..<4 {
        let a = Float(k) / 4 * 2 * .pi + .pi / 4
        let e: Float = 50 * .pi / 180
        let d = V3(cos(a) * cos(e), sin(e), sin(a) * cos(e))
        s.rootNode.addChildNode(directional(d, color: hex(0xF3F1EE), intensity: dome, shadows: true, radius: 20, subject: subject))
    }
    if let (c, i) = rim {
        s.rootNode.addChildNode(directional(V3(0.5, 0.55, -1.0), color: c, intensity: i, shadows: false, radius: 0, subject: subject))
        s.rootNode.addChildNode(directional(V3(-0.6, 0.35, -1.0), color: c, intensity: i * 0.6, shadows: false, radius: 0, subject: subject))
    }
}

func makeCamera(_ scene: SCNScene, fov: CGFloat, at p: SCNVector3, lookAt t: SCNVector3) -> SCNNode {
    let c = SCNCamera()
    c.fieldOfView = fov
    c.zNear = 0.1
    c.zFar = 400
    c.wantsHDR = false
    let n = SCNNode()
    n.camera = c
    n.position = p
    scene.rootNode.addChildNode(n)
    n.look(at: t)
    return n
}

/// Camera looking at the subject from a given elevation, distance chosen so the
/// subject's bounding sphere fills `fill` of the frame's shorter half-extent.
func frame(_ s: SCNScene, _ subject: SCNNode, fov: Float, elevation: Float, azimuth: Float = 0, fill: Float = 0.62,
           aspect: Float = 1, target: V3? = nil) -> SCNNode {
    let (c, r) = subject.boundingSphere
    let center = target ?? subject.simdConvertPosition(V3(Float(c.x), Float(c.y), Float(c.z)), to: nil)
    let half = tan(fov * .pi / 360) * min(1, aspect)
    let dist = Float(r) / (half * fill)
    let e = elevation * .pi / 180, a = azimuth * .pi / 180
    let pos = center + V3(sin(a) * cos(e), sin(e), cos(a) * cos(e)) * dist
    return makeCamera(s, fov: CGFloat(fov), at: scn(pos), lookAt: scn(center))
}

// MARK: - Rendering ---------------------------------------------------------------------

/// Raw BGRA (premultiplied sRGB) bytes of a SceneKit snapshot.
func snapshot(_ scene: SCNScene, _ camera: SCNNode, _ W: Int, _ H: Int) -> (Data, Int) {
    let r = SCNRenderer(device: device, options: nil)
    r.scene = scene
    r.pointOfView = camera
    r.autoenablesDefaultLighting = false
    let img = r.snapshot(atTime: 0, with: CGSize(width: W, height: H), antialiasingMode: .multisampling4X)
    guard let cg = img.cgImage(forProposedRect: nil, context: nil, hints: nil),
          cg.width == W, cg.height == H, cg.bitsPerPixel == 32 else { fatalError("snapshot failed") }
    return (cg.dataProvider!.data! as Data, cg.bytesPerRow)
}

/// Render a Shot to an un-premultiplied sRGB RGBA image of w×h.
func render(_ shot: Shot, _ w: Int, _ h: Int) -> CGImage {
    let ss = max(1, supersample)
    let W = w * ss, H = h * ss
    let inv = 1 / Float(ss * ss)

    // 1. Beauty pass → linear premultiplied at output resolution.
    var beauty = [Float](repeating: 0, count: w * h * 4)
    do {
        let (data, bpr) = snapshot(shot.scene, shot.camera, W, H)
        data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            let s = raw.bindMemory(to: UInt8.self).baseAddress!
            beauty.withUnsafeMutableBufferPointer { bb in
                let o = bb.baseAddress!
                for y in 0..<h {
                    for x in 0..<w {
                        var r: Float = 0, g: Float = 0, b: Float = 0, a: Float = 0
                        for sy in 0..<ss {
                            let row = s + (y * ss + sy) * bpr + x * ss * 4
                            for sx in 0..<ss {
                                let p = row + sx * 4
                                if p[3] == 0 { continue }
                                let al = Float(p[3]) / 255
                                let k = 255 / Float(p[3])   // un-premultiply in sRGB, linearise, re-premultiply
                                b += srgbToLinear[min(255, Int(Float(p[0]) * k + 0.5))] * al
                                g += srgbToLinear[min(255, Int(Float(p[1]) * k + 0.5))] * al
                                r += srgbToLinear[min(255, Int(Float(p[2]) * k + 0.5))] * al
                                a += al
                            }
                        }
                        let q = o + (y * w + x) * 4
                        q[0] = r * inv; q[1] = g * inv; q[2] = b * inv; q[3] = a * inv
                    }
                }
            }
        }
    }

    // 2. Floor passes → shadow coverage at output resolution.
    var mask = [Float](repeating: 0, count: w * h)
    if shot.shadow.enabled {
        let sp = shot.shadow
        let scene = shot.scene
        let savedEnv = scene.lightingEnvironment.intensity
        scene.lightingEnvironment.intensity = 0
        var hiddenLights: [SCNNode] = []
        scene.rootNode.enumerateHierarchy { n, _ in if n.light != nil && !n.isHidden { n.isHidden = true; hiddenLights.append(n) } }
        var touched: [SCNMaterial] = []
        shot.subject.enumerateHierarchy { n, _ in
            for m in n.geometry?.materials ?? [] { m.colorBufferWriteMask = []; touched.append(m) }
        }
        let floorMat = SCNMaterial()
        floorMat.lightingModel = .lambert
        floorMat.diffuse.contents = NSColor.white
        let floor = SCNNode(geometry: SCNPlane(width: 400, height: 400))
        floor.geometry!.materials = [floorMat]
        floor.eulerAngles.x = -.pi / 2
        floor.position = SCNVector3(0, sp.floorY, 0)
        floor.castsShadow = false
        scene.rootNode.addChildNode(floor)

        var dirs: [(V3, Float)] = [(sp.key, sp.keyWeight)]
        let zMin = sin(sp.domeMinElevation * .pi / 180)
        for k in 0..<sp.domeCount {
            let f = (Float(k) + 0.5) / Float(sp.domeCount)
            let y = zMin + (1 - zMin) * f                       // uniform in solid angle
            let a = Float(k) * 2.399963                          // golden angle
            let rxz = sqrt(max(0, 1 - y * y))
            dirs.append((V3(cos(a) * rxz, y, sin(a) * rxz), (1 - sp.keyWeight) / Float(sp.domeCount)))
        }
        for (d, weight) in dirs {
            let ln = directional(d, color: .white, intensity: 600, shadows: true, radius: sp.radius, subject: shot.subject)
            scene.rootNode.addChildNode(ln)
            let (data, bpr) = snapshot(scene, shot.camera, w, h)
            ln.removeFromParentNode()
            data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
                let s = raw.bindMemory(to: UInt8.self).baseAddress!
                // Unshadowed floor value = brightest fully covered floor pixel.
                var v0: Float = 0
                for y in stride(from: 0, to: h, by: 2) {
                    for x in stride(from: 0, to: w, by: 2) {
                        let p = s + y * bpr + x * 4
                        if p[3] == 255 { v0 = max(v0, srgbToLinear[Int(p[1])]) }
                    }
                }
                guard v0 > 0 else { return }
                mask.withUnsafeMutableBufferPointer { mb in
                    beauty.withUnsafeBufferPointer { bb in
                        for y in 0..<h {
                            for x in 0..<w {
                                let p = s + y * bpr + x * 4
                                let a = Float(p[3]) / 255
                                var sh: Float = 0
                                if a > 0.004 {
                                    let v = srgbToLinear[min(255, Int(Float(p[1]) / a + 0.5))]
                                    sh = min(max(1 - v / v0, 0), 1)
                                }
                                // Where the (invisible) object hides the floor, assume shadow under it.
                                sh = a * sh + (1 - a) * bb[(y * w + x) * 4 + 3]
                                mb[y * w + x] += sh * weight
                            }
                        }
                    }
                }
            }
        }
        floor.removeFromParentNode()
        for m in touched { m.colorBufferWriteMask = .all }
        for n in hiddenLights { n.isHidden = false }
        scene.lightingEnvironment.intensity = savedEnv
    }

    // 3. Composite beauty over the warm shadow, encode (un-premultiplied sRGB).
    let sc = Palette.contact.usingColorSpace(.sRGB)!
    let scl = [srgbToLinear[Int(sc.redComponent * 255 + 0.5)], srgbToLinear[Int(sc.greenComponent * 255 + 0.5)],
               srgbToLinear[Int(sc.blueComponent * 255 + 0.5)]]
    var out = [UInt8](repeating: 0, count: w * h * 4)
    let op = shot.shadow.opacity
    beauty.withUnsafeBufferPointer { bb in
        mask.withUnsafeBufferPointer { mb in
            out.withUnsafeMutableBufferPointer { ob in
                for i in 0..<(w * h) {
                    let ba = bb[i * 4 + 3]
                    let sa = min(mb[i] * op, 1)
                    let a = ba + sa * (1 - ba)
                    if a < 0.0005 { continue }
                    for c in 0..<3 {
                        let v = bb[i * 4 + c] + scl[c] * sa * (1 - ba)
                        ob[i * 4 + c] = UInt8(toSRGB(v / a) * 255 + 0.5)
                    }
                    ob[i * 4 + 3] = UInt8(min(a, 1) * 255 + 0.5)
                }
            }
        }
    }
    let provider = CGDataProvider(data: Data(out) as CFData)!
    return CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4, space: sRGB,
                   bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.last.rawValue),
                   provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)!
}

func savePNG(_ img: CGImage, _ name: String) {
    let data = NSBitmapImageRep(cgImage: img).representation(using: .png, properties: [:])!
    try! data.write(to: URL(fileURLWithPath: outDir + "/" + name))
    print("  wrote \(name) \(img.width)×\(img.height)  \(data.count / 1024) KB")
}

/// Project a world point with a perspective camera to top-left normalised image coords.
func project(_ p: V3, camera: SCNNode, aspect: Float) -> CGPoint {
    let v = simd_inverse(camera.simdWorldTransform) * SIMD4<Float>(p.x, p.y, p.z, 1)
    let t = tan(Float(camera.camera!.fieldOfView) * .pi / 360)
    let xn = (v.x / -v.z) / (t * aspect), yn = (v.y / -v.z) / t
    return CGPoint(x: CGFloat((xn + 1) / 2), y: CGFloat((1 - yn) / 2))
}

/// Lowest world-space y of a node's geometry (to rest objects on the floor).
func lowestY(_ node: SCNNode) -> Float {
    var minY: Float = .infinity
    node.enumerateHierarchy { n, _ in
        guard let src = n.geometry?.sources(for: .vertex).first else { return }
        let stride = src.dataStride, off = src.dataOffset
        src.data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            for i in 0..<src.vectorCount {
                let base = raw.baseAddress!.advanced(by: i * stride + off)
                let p = V3(base.load(as: Float.self), base.advanced(by: 4).load(as: Float.self), base.advanced(by: 8).load(as: Float.self))
                minY = min(minY, n.simdConvertPosition(p, to: nil).y)
            }
        }
    }
    return minY
}

// MARK: - Shared models ---------------------------------------------------------------------

/// Stack of three pebbles: sage (bottom), dusty blue (middle), mint (top).
func pebbleStack() -> SCNNode {
    let root = SCNNode()
    let bottom = PebbleSpec(rx: 1.5, ry: 0.6, rz: 1.05, n: 2.5, m: 2.6, egg: 0.0, sag: 0.18, wobble: 0.015, seed: 1)
    let middle = PebbleSpec(rx: 1.08, ry: 0.44, rz: 0.82, n: 2.3, m: 2.3, egg: -0.05, sag: 0.1, wobble: 0.02, seed: 2.3)
    let top = PebbleSpec(rx: 0.86, ry: 0.5, rz: 0.66, n: 2.05, m: 2.05, egg: 0.16, sag: 0.08, wobble: 0.015, seed: 4.1)
    let b = pebble(bottom, Palette.sage)
    b.position = SCNVector3(0, CGFloat(pebbleBottom(bottom)), 0)
    root.addChildNode(b)
    let bTop = pebbleBottom(bottom) + bottom.ry
    let mY = bTop + pebbleBottom(middle) - 0.05
    let m = pebble(middle, Palette.blue)
    m.position = SCNVector3(-0.22, CGFloat(mY), 0.04)
    m.eulerAngles = SCNVector3(0, deg(-8), deg(5))
    root.addChildNode(m)
    let t = pebble(top, Palette.mint)
    t.position = SCNVector3(-0.02, CGFloat(mY + middle.ry + pebbleBottom(top) - 0.06), 0.0)
    t.eulerAngles = SCNVector3(0, deg(10), deg(10))
    root.addChildNode(t)
    return root
}

struct PhoneModel { let node: SCNNode; let screenSize: CGSize; let screenCorner: CGFloat; let screenZ: CGFloat }

/// Soft matte phone: rounded clay body, screen inset on the front.
func makePhone(body color: NSColor, screen: SCNMaterial) -> PhoneModel {
    let W: CGFloat = 0.74, H: CGFloat = 1.52, D: CGFloat = 0.1, R: CGFloat = 0.13
    let root = SCNNode()
    let body = slab(roundedRectPath(W, H, R), depth: D, chamfer: 0.04)
    let m = clay(color, rough: 0.85, grain: 0.2, grainScale: (3, 6))
    body.materials = [m, m, m, m, m]
    root.addChildNode(SCNNode(geometry: body))
    let bezel: CGFloat = 0.055
    let sw = W - 2 * bezel, sh = H - 2 * bezel, sr = R - bezel * 0.9
    let plane = SCNPlane(width: sw, height: sh)
    plane.cornerRadius = sr
    plane.cornerSegmentCount = 24
    plane.materials = [screen]
    let z = D / 2 + 0.0015
    let sn = SCNNode(geometry: plane)
    sn.position = SCNVector3(0, 0, z)
    root.addChildNode(sn)
    for (x, y, len) in [(-W / 2, CGFloat(0.38), CGFloat(0.12)), (-W / 2, 0.18, 0.16), (W / 2, 0.26, 0.24)] {
        let c = SCNCapsule(capRadius: 0.016, height: len)
        c.materials = [m]
        let n = SCNNode(geometry: c)
        n.position = SCNVector3(x, y, 0)
        root.addChildNode(n)
    }
    return PhoneModel(node: root, screenSize: CGSize(width: sw, height: sh), screenCorner: sr, screenZ: z)
}

/// Matte screen for the hero phone: deep ink with a tiny sage pebble glyph.
func inkScreen() -> SCNMaterial {
    let m = clay(Palette.ink, rough: 0.55, grain: 0)
    m.diffuse.contents = makeImage(296, 616) { ctx in
        ctx.setFillColor(cgc(Palette.ink)); ctx.fill(CGRect(x: 0, y: 0, width: 296, height: 616))
        ctx.setFillColor(cgc(hex(0x8C9D79, 0.9)))
        ctx.fillEllipse(in: CGRect(x: 98, y: 280, width: 100, height: 72))
    }
    return m
}

// MARK: - Assets ------------------------------------------------------------------------------

func heroShot() -> Shot {
    let s = newScene()
    let subject = SCNNode()
    s.rootNode.addChildNode(subject)
    subject.addChildNode(pebbleStack())
    let phone = makePhone(body: hex(0xEFE6DC), screen: inkScreen())
    phone.node.scale = SCNVector3(0.78, 0.78, 0.78)
    phone.node.eulerAngles = SCNVector3(deg(-6), deg(-24), deg(16))
    phone.node.position = SCNVector3(1.62, 0.6, 0.42)
    subject.addChildNode(phone.node)
    phone.node.simdPosition.y -= lowestY(phone.node) - 0.002
    softRig(s, subject: subject)
    let cam = frame(s, subject, fov: 20, elevation: 11, azimuth: -4, fill: 0.88, aspect: 1.6, target: V3(0.2, 1.18, 0.1))
    return Shot(scene: s, camera: cam, subject: subject)
}

func orbShot(live: Bool) -> Shot {
    let s = newScene()
    let subject = SCNNode()
    s.rootNode.addChildNode(subject)
    let spec = PebbleSpec(rx: 1.0, ry: 0.5, rz: 0.9, n: 2.15, m: 2.4, egg: 0.04, sag: 0.2, wobble: 0.012, seed: 3)
    let p = pebble(spec, live ? Palette.blue : Palette.sage)
    p.position = SCNVector3(0, CGFloat(pebbleBottom(spec)), 0)
    p.eulerAngles.y = deg(-12)
    subject.addChildNode(p)
    softRig(s, subject: subject, rim: live ? (Palette.mint, 650) : nil)
    let cam = frame(s, subject, fov: 20, elevation: 32, fill: 0.66, target: V3(0, 0.32, 0))
    return Shot(scene: s, camera: cam, subject: subject)
}

func iconCamera(_ s: SCNScene, _ subject: SCNNode, elevation: Float = 20, fill: Float = 0.62, target: V3? = nil) -> SCNNode {
    frame(s, subject, fov: 20, elevation: elevation, fill: fill, target: target)
}

/// Pebble with a debossed check mark on its top face.
func checkShot() -> Shot {
    let s = newScene()
    let subject = SCNNode()
    s.rootNode.addChildNode(subject)
    let A = SIMD2<Float>(-0.40, -0.02), B = SIMD2<Float>(-0.10, 0.26), C = SIMD2<Float>(0.44, -0.30)
    func segDist(_ p: SIMD2<Float>, _ a: SIMD2<Float>, _ b: SIMD2<Float>) -> Float {
        let ab = b - a
        let t = min(max(simd_dot(p - a, ab) / simd_dot(ab, ab), 0), 1)
        return simd_length(p - (a + ab * t))
    }
    var spec = PebbleSpec(rx: 1.0, ry: 0.42, rz: 0.92, n: 2.2, m: 2.6, egg: 0.03, sag: 0.2, wobble: 0.01, seed: 5, segments: 640)
    spec.displace = { p in
        guard p.y > 0 else { return 0 }
        let d = min(segDist(SIMD2(p.x, p.z), A, B), segDist(SIMD2(p.x, p.z), B, C))
        let w: Float = 0.11
        guard d < w else { return 0 }
        return 0.05 * 0.5 * (1 + cos(.pi * d / w)) * smoothstep(0.15, 0.35, p.y)
    }
    let p = pebble(spec, Palette.sage)
    p.position = SCNVector3(0, CGFloat(pebbleBottom(spec)), 0)
    subject.addChildNode(p)
    softRig(s, subject: subject)
    let cam = iconCamera(s, subject, elevation: 40, fill: 0.66, target: V3(0, 0.3, 0))
    return Shot(scene: s, camera: cam, subject: subject)
}

/// Chunky rounded pointer standing on its tail.
func cursorShot() -> Shot {
    let s = newScene()
    let subject = SCNNode()
    s.rootNode.addChildNode(subject)
    let pts: [CGPoint] = [CGPoint(x: 0, y: 0), CGPoint(x: 0, y: -1.0), CGPoint(x: 0.27, y: -0.77), CGPoint(x: 0.43, y: -1.12),
                          CGPoint(x: 0.61, y: -1.04), CGPoint(x: 0.45, y: -0.7), CGPoint(x: 0.76, y: -0.7)]
    let poly = CGMutablePath()
    poly.addLines(between: pts)
    poly.closeSubpath()
    var t = CGAffineTransform(scaleX: 1.5, y: 1.5).translatedBy(x: -0.36, y: 0.56)
    let scaled = poly.copy(using: &t)!
    let rounded = scaled.union(scaled.copy(strokingWithWidth: 0.16, lineCap: .round, lineJoin: .round, miterLimit: 1))
    let arrow = slab(rounded, depth: 0.36, chamfer: 0.15)
    let m = clay(Palette.blue, grainScale: (3, 3))
    arrow.materials = [m, m, m, m, m]
    let an = SCNNode(geometry: arrow)
    an.eulerAngles = SCNVector3(deg(-4), deg(-26), deg(10))
    subject.addChildNode(an)
    an.simdPosition.y -= lowestY(an)
    softRig(s, subject: subject)
    let cam = iconCamera(s, subject, elevation: 14, fill: 0.64)
    return Shot(scene: s, camera: cam, subject: subject)
}

/// Rounded microphone: mint capsule head with debossed holes, sage yoke, pebble base.
func micShot() -> Shot {
    let s = newScene()
    let subject = SCNNode()
    s.rootNode.addChildNode(subject)
    let g = SCNNode()
    g.eulerAngles.y = deg(-18)
    subject.addChildNode(g)
    let baseSpec = PebbleSpec(rx: 0.62, ry: 0.13, rz: 0.55, n: 2.2, m: 2.6, sag: 0.25, wobble: 0.01, seed: 2)
    let base = pebble(baseSpec, Palette.sage)
    base.position = SCNVector3(0, CGFloat(pebbleBottom(baseSpec)), 0)
    g.addChildNode(base)
    let baseTop = CGFloat(pebbleBottom(baseSpec) + baseSpec.ry)
    let sage = clay(Palette.sage, grainScale: (2, 4))
    let stemH: CGFloat = 0.36
    let stem = SCNCylinder(radius: 0.075, height: stemH)
    stem.materials = [sage]
    let sn = SCNNode(geometry: stem)
    sn.position = SCNVector3(0, baseTop + stemH / 2 - 0.02, 0)
    g.addChildNode(sn)
    let yr: Float = 0.6
    let yc = Float(baseTop + stemH) + yr - 0.04
    var yoke: [V3] = []
    for i in 0...20 { yoke.append(V3(-yr, yc + 0.28 - 0.28 * Float(i) / 20, 0)) }
    for i in 1...80 { let a = Float.pi + Float(i) / 80 * .pi; yoke.append(V3(yr * cos(a), yc + yr * sin(a), 0)) }
    for i in 1...20 { yoke.append(V3(yr, yc + 0.28 * Float(i) / 20, 0)) }
    let yg = tube(yoke, sides: 32) { _ in 0.075 }
    yg.materials = [sage]
    g.addChildNode(SCNNode(geometry: yg))
    for x in [-yr, yr] {
        let cap = SCNSphere(radius: 0.075); cap.materials = [sage]
        let c = SCNNode(geometry: cap); c.simdPosition = V3(x, yc + 0.28, 0); g.addChildNode(c)
    }
    let head = SCNCapsule(capRadius: 0.42, height: 1.3)
    head.radialSegmentCount = 96
    head.heightSegmentCount = 48
    let holes = normalMap(1024, 1024, smoothness: 0.6, contrast: 1.2) { ctx in
        ctx.setFillColor(cgc(.white)); ctx.fill(CGRect(x: 0, y: 0, width: 1024, height: 1024))
        ctx.setFillColor(cgc(NSColor(white: 0.25, alpha: 1)))
        let cols = 30, rows = 30
        for r in 4..<(rows - 4) {
            for k in 0..<cols {
                let x = (CGFloat(k) + (r % 2 == 0 ? 0.25 : 0.75)) / CGFloat(cols) * 1024
                let y = (CGFloat(r) + 0.5) / CGFloat(rows) * 1024
                ctx.fillEllipse(in: CGRect(x: x - 9, y: y - 9, width: 18, height: 18))
            }
        }
    }
    let hm = clay(Palette.mint, grain: 0)
    hm.normal.contents = holes
    hm.normal.intensity = 0.9
    head.materials = [hm]
    let hn = SCNNode(geometry: head)
    hn.simdPosition = V3(0, yc + 0.12, 0)
    g.addChildNode(hn)
    softRig(s, subject: subject)
    let cam = iconCamera(s, subject, elevation: 16, fill: 0.64)
    return Shot(scene: s, camera: cam, subject: subject)
}

/// Soft rounded display on a pebble foot.
func screenShot() -> Shot {
    let s = newScene()
    let subject = SCNNode()
    s.rootNode.addChildNode(subject)
    let g = SCNNode()
    g.eulerAngles.y = deg(-20)
    subject.addChildNode(g)
    let footSpec = PebbleSpec(rx: 0.6, ry: 0.11, rz: 0.42, n: 2.4, m: 2.6, sag: 0.25, wobble: 0.01, seed: 7)
    let foot = pebble(footSpec, Palette.sage)
    foot.position = SCNVector3(0, CGFloat(pebbleBottom(footSpec)), 0.02)
    g.addChildNode(foot)
    let neck = SCNCapsule(capRadius: 0.1, height: 0.62)
    neck.materials = [clay(Palette.sage, grainScale: (2, 3))]
    let nn = SCNNode(geometry: neck)
    nn.position = SCNVector3(0, 0.38, -0.04)
    g.addChildNode(nn)
    let PW: CGFloat = 2.0, PH: CGFloat = 1.34, PT: CGFloat = 0.2
    let panel = slab(roundedRectPath(PW, PH, 0.2), depth: PT, chamfer: 0.09)
    let bm = clay(Palette.blue, grainScale: (4, 3))
    panel.materials = [bm, bm, bm, bm, bm]
    let pn = SCNNode(geometry: panel)
    pn.position = SCNVector3(0, 1.27, 0.06)
    pn.eulerAngles.x = deg(-4)
    g.addChildNode(pn)
    let scr = slab(roundedRectPath(PW - 0.26, PH - 0.26, 0.1), depth: 0.03, chamfer: 0.012)
    let sm = clay(hex(0xD6E3CE), rough: 0.8, grain: 0.15, grainScale: (3, 2))
    scr.materials = [sm, sm, sm, sm, sm]
    let sc = SCNNode(geometry: scr)
    sc.position = SCNVector3(0, 0, PT / 2 - 0.004)
    pn.addChildNode(sc)
    let dotSpec = PebbleSpec(rx: 0.09, ry: 0.045, rz: 0.09, n: 2, m: 2, sag: 0, wobble: 0, segments: 64)
    let dot = pebble(dotSpec, Palette.sageDeep, grainScale: (1, 1))
    dot.eulerAngles.x = .pi / 2
    dot.position = SCNVector3(PW / 2 - 0.3, PH / 2 - 0.3, PT / 2 + 0.02)
    pn.addChildNode(dot)
    softRig(s, subject: subject)
    let cam = iconCamera(s, subject, elevation: 14, fill: 0.62)
    return Shot(scene: s, camera: cam, subject: subject)
}

// MARK: - Phone asset (front view, pure black screen) ------------------------------

var phoneScreenRect: [String: Any] = [:]

func phoneShot(w: Int, h: Int) -> Shot {
    let s = newScene()
    let subject = SCNNode()
    s.rootNode.addChildNode(subject)
    let phone = makePhone(body: Palette.sage, screen: pureBlack())
    phone.node.eulerAngles = SCNVector3(0, deg(-14), 0)
    subject.addChildNode(phone.node)
    phone.node.simdPosition.y -= lowestY(phone.node) - 0.002
    softRig(s, subject: subject)
    let cam = makeCamera(s, fov: 12, at: v3(0, 1.35, 8.6), lookAt: v3(0, 0.74, 0))
    let sw = Float(phone.screenSize.width) / 2, sh = Float(phone.screenSize.height) / 2, z = Float(phone.screenZ)
    let aspect = Float(w) / Float(h)
    let corners = [V3(-sw, sh, z), V3(sw, sh, z), V3(sw, -sh, z), V3(-sw, -sh, z)].map {
        project(phone.node.simdConvertPosition($0, to: nil), camera: cam, aspect: aspect)
    }
    let (tl, tr, br, bl) = (corners[0], corners[1], corners[2], corners[3])
    let x0 = max(tl.x, bl.x), x1 = min(tr.x, br.x), y0 = max(tl.y, tr.y), y1 = min(bl.y, br.y)
    func r4(_ v: CGFloat) -> Double { (Double(v) * 10000).rounded() / 10000 }
    phoneScreenRect = [
        "x": r4(x0), "y": r4(y0), "w": r4(x1 - x0), "h": r4(y1 - y0),
        "cornerRadius": r4(CGFloat(Float(phone.screenCorner) / (2 * sw)) * (x1 - x0)),
        "corners": corners.map { ["x": r4($0.x), "y": r4($0.y)] },
        "note": "x,y,w,h: largest axis-aligned rect inside the (slightly perspective) black screen, normalised to image size, origin top-left. cornerRadius in normalised-x units. corners: TL,TR,BR,BL.",
    ]
    return Shot(scene: s, camera: cam, subject: subject, shadow: ShadowSpec(opacity: 0.45))
}

// MARK: - Registry ----------------------------------------------------------------------

struct Asset { let name: String; let file: String; let w: Int; let h: Int; let build: () -> Shot }

let assets: [Asset] = [
    Asset(name: "hero", file: "art-hero.png", w: 2400, h: 1500) { heroShot() },
    Asset(name: "orb", file: "art-orb.png", w: 1200, h: 1200) { orbShot(live: false) },
    Asset(name: "orb-live", file: "art-orb-live.png", w: 1200, h: 1200) { orbShot(live: true) },
    Asset(name: "screen", file: "art-screen.png", w: 1024, h: 1024) { screenShot() },
    Asset(name: "cursor", file: "art-cursor.png", w: 1024, h: 1024) { cursorShot() },
    Asset(name: "mic", file: "art-mic.png", w: 1024, h: 1024) { micShot() },
    Asset(name: "check", file: "art-check.png", w: 1024, h: 1024) { checkShot() },
    Asset(name: "phone", file: "art-phone.png", w: 1200, h: 1800) { phoneShot(w: 1200, h: 1800) },
]

try? fm.createDirectory(atPath: outDir, withIntermediateDirectories: true)
for a in assets where requested.isEmpty || requested.contains(a.name) {
    let t0 = Date()
    print("rendering \(a.name)…")
    let shot = a.build()
    savePNG(render(shot, a.w, a.h), a.file)
    if a.name == "phone" {
        let json = try! JSONSerialization.data(withJSONObject: phoneScreenRect, options: [.prettyPrinted, .sortedKeys])
        try! json.write(to: URL(fileURLWithPath: outDir + "/art-phone.json"))
        print("  wrote art-phone.json")
    }
    print(String(format: "  %.1fs", Date().timeIntervalSince(t0)))
}

// MARK: - Contact sheet ------------------------------------------------------------------

if let path = contactPath {
    let files = assets.map(\.file).filter { fm.fileExists(atPath: outDir + "/" + $0) }
    let cell = 520, cols = 4, pad = 30
    let rows = (files.count + cols - 1) / cols
    let W = cols * cell + (cols + 1) * pad, H = rows * cell + (rows + 1) * pad
    let sheet = makeImage(W, H) { ctx in
        ctx.setFillColor(cgc(Palette.cream)); ctx.fill(CGRect(x: 0, y: 0, width: W, height: H))
        for (i, f) in files.enumerated() {
            guard let img = NSImage(contentsOfFile: outDir + "/" + f)?.cgImage(forProposedRect: nil, context: nil, hints: nil) else { continue }
            let col = i % cols, row = i / cols
            let x = pad + col * (cell + pad), y = H - (pad + (row + 1) * cell + row * pad)
            let s = min(CGFloat(cell) / CGFloat(img.width), CGFloat(cell) / CGFloat(img.height))
            let dw = CGFloat(img.width) * s, dh = CGFloat(img.height) * s
            ctx.draw(img, in: CGRect(x: CGFloat(x) + (CGFloat(cell) - dw) / 2, y: CGFloat(y) + (CGFloat(cell) - dh) / 2, width: dw, height: dh))
        }
    }
    try! NSBitmapImageRep(cgImage: sheet).representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: path))
    print("contact sheet → \(path)")
}
