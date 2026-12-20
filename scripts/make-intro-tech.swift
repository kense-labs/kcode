// Draws the intro's three plates: one scene at three moments, played as a
// timelapse (intro.luau's world, bluehour and sunrise). A night sky where
// the galaxy rises from the horizon, over a still dark mirror holding it,
// the horizon at the intro shader's HORIZON (0.62).
// Starlight first, then the galaxy surfacing, then the galaxy in full.
// Usage: swift scripts/make-intro-tech.swift

import AppKit

let art = URL(fileURLWithPath: CommandLine.arguments[0])
    .deletingLastPathComponent().deletingLastPathComponent()
    .appendingPathComponent("apps/zgx/ui/assets/art")

let w = 1920
let h = 1080
let horizon = 0.62
let skyRows = Int(Double(h) * horizon)
let aspect = Double(w) / Double(h)

struct Tint { var r: Double; var g: Double; var b: Double }
func mix(_ a: Tint, _ b: Tint, _ p: Double) -> Tint {
    let t = max(0, min(1, p))
    return Tint(r: a.r + (b.r - a.r) * t, g: a.g + (b.g - a.g) * t, b: a.b + (b.b - a.b) * t)
}
func add(_ a: Tint, _ b: Tint, _ p: Double) -> Tint {
    Tint(r: a.r + b.r * p, g: a.g + b.g * p, b: a.b + b.b * p)
}
func byte(_ x: Double) -> UInt8 { UInt8(max(0, min(255, x.rounded()))) }

// Value noise and its fractal sum, for the galaxy's clouds and dust.
func hash(_ x: Int, _ y: Int) -> Double {
    var n = UInt64(bitPattern: Int64(x &* 374761393 &+ y &* 668265263))
    n = (n ^ (n >> 13)) &* 1274126177
    return Double((n ^ (n >> 16)) & 0xffff) / 65535
}
func noise(_ x: Double, _ y: Double) -> Double {
    let xi = Int(floor(x)), yi = Int(floor(y))
    let xf = x - floor(x), yf = y - floor(y)
    let u = xf * xf * (3 - 2 * xf), v = yf * yf * (3 - 2 * yf)
    let a = hash(xi, yi), b = hash(xi + 1, yi), c = hash(xi, yi + 1), d = hash(xi + 1, yi + 1)
    return a + (b - a) * u + (c - a) * v + (a - b - c + d) * u * v
}
func fbm(_ x: Double, _ y: Double) -> Double {
    var sum = 0.0, amp = 0.5, f = 1.0
    for _ in 0..<5 {
        sum += amp * noise(x * f, y * f)
        f *= 2.03
        amp *= 0.5
    }
    return sum
}

struct Moment {
    var galaxy: Double
    var stars: Double
    var glow: Double
}

let moments: [(String, Moment)] = [
    ("kense-plate-1.jpg", Moment(galaxy: 0.25, stars: 0.6, glow: 0.4)),
    ("kense-plate-2.jpg", Moment(galaxy: 0.65, stars: 0.85, glow: 0.7)),
    ("kense-plate-3.jpg", Moment(galaxy: 1, stars: 1, glow: 1)),
]

let kense = Tint(r: 77, g: 96, b: 253)
let zenith = Tint(r: 3, g: 4, b: 14)
let low = Tint(r: 16, g: 20, b: 66)
let dawn = Tint(r: 120, g: 140, b: 255)
let plain = Tint(r: 4, g: 5, b: 20)

// The galaxy's band: rising from the horizon at the left, its core sitting
// on the horizon, arcing up and over to the top right.
let core = (x: 0.16 * aspect, y: 0.58)
let angle = 0.6
func band(_ x: Double, _ y: Double) -> (along: Double, across: Double) {
    let dx = x * aspect - core.x, dy = y - core.y
    let along = dx * cos(angle) - dy * sin(angle)
    let bend = 0.06 * along * along
    return (along, dx * sin(angle) + dy * cos(angle) - bend)
}

func galaxy(_ x: Double, _ y: Double) -> Tint {
    let (along, across) = band(x, y)
    let width = 0.09 + 0.07 * max(0, along)
    let cloud = fbm(along * 3.2 + 7, across * 9 + 3)
    var density = exp(-pow(across / width, 2)) * (0.45 + 0.9 * cloud)
    let bulge = exp(-pow(along / 0.32, 2) - pow(across / 0.12, 2))
    density += bulge * 0.55
    // Dust lanes split the band down its middle.
    let lane = exp(-pow((across - 0.012 * (fbm(along * 5, 1) - 0.5)) / (0.018 + 0.01 * along), 2))
    density *= 1 - 0.75 * lane * fbm(along * 6 + 2, across * 30) * 1.5
    density *= max(0, min(1, (along + 0.35) * 2))
    density = max(0, density)
    var c = mix(Tint(r: 30, g: 40, b: 150), kense, min(1, density * 1.4))
    c = mix(c, Tint(r: 170, g: 150, b: 255), min(1, max(0, density - 0.45) * 1.8))
    c = mix(c, Tint(r: 255, g: 226, b: 240), min(1, max(0, density - 0.9) * 1.6 + bulge * 0.35))
    return Tint(r: c.r * density, g: c.g * density, b: c.b * density)
}

var lcg: UInt64 = 0x5059_4c4f_4e53_0001
func next() -> Double {
    lcg = lcg &* 6364136223846793005 &+ 1442695040888963407
    return Double(lcg >> 11) / Double(1 << 53)
}

// Stars, denser along the galaxy.
struct Star { var x: Double; var y: Double; var lum: Double; var tint: Tint }
var stars: [Star] = []
let starTints = [Tint(r: 255, g: 255, b: 255), Tint(r: 200, g: 215, b: 255), Tint(r: 170, g: 185, b: 255), Tint(r: 255, g: 230, b: 240)]
while stars.count < 5200 {
    let x = next(), y = next() * horizon
    let (_, across) = band(x, y)
    let near = exp(-pow(across / 0.16, 2))
    if next() > 0.25 + 0.75 * near { continue }
    let lum = pow(next(), 6) * 0.95 + 0.05
    stars.append(Star(x: x, y: y, lum: lum, tint: starTints[Int(next() * 4) % 4]))
}

func render(_ m: Moment) -> CGImage {
    // The sky first, so the plain can mirror it, stars and all.
    var sky = [Tint](repeating: zenith, count: w * skyRows)
    for row in 0..<skyRows {
        let y = (Double(row) + 0.5) / Double(h)
        let up = (horizon - y) / horizon
        for col in 0..<w {
            let x = (Double(col) + 0.5) / Double(w)
            var c = mix(low, zenith, pow(up, 0.6))
            c = mix(c, dawn, m.glow * 0.45 * exp(-pow((horizon - y) * 14, 2)))
            c = add(c, galaxy(x, y), m.galaxy)
            sky[row * w + col] = c
        }
    }
    for s in stars {
        let cx = s.x * Double(w), cy = s.y * Double(h)
        let lum = s.lum * m.stars
        let radius = 0.55 + 1.6 * s.lum
        let reach = Int(ceil(radius * 3))
        for oy in -reach...reach {
            for ox in -reach...reach {
                let px = Int(cx) + ox, py = Int(cy) + oy
                if px < 0 || px >= w || py < 0 || py >= skyRows { continue }
                let d2 = pow(Double(px) + 0.5 - cx, 2) + pow(Double(py) + 0.5 - cy, 2)
                let v = lum * exp(-d2 / (radius * radius))
                if v < 0.002 { continue }
                sky[py * w + px] = add(sky[py * w + px], s.tint, v)
            }
        }
        // The brightest few flare in a fine cross.
        if s.lum > 0.9 {
            for k in -18...18 where k != 0 {
                let fall = lum * 0.5 * exp(-Double(abs(k)) / 5)
                for (px, py) in [(Int(cx) + k, Int(cy)), (Int(cx), Int(cy) + k)] {
                    if px < 0 || px >= w || py < 0 || py >= skyRows { continue }
                    sky[py * w + px] = add(sky[py * w + px], s.tint, fall)
                }
            }
        }
    }

    var pixels = [UInt8](repeating: 255, count: w * h * 4)
    var seed: UInt64 = 0x4b45_4e53_4520_2026
    for row in 0..<h {
        let y = (Double(row) + 0.5) / Double(h)
        for col in 0..<w {
            let x = (Double(col) + 0.5) / Double(w)
            var c: Tint
            if row < skyRows {
                c = sky[row * w + col]
            } else {
                let below = y - horizon
                // A dark mirror holding the sky, fading toward the eye.
                let mirror = max(0, min(skyRows - 1, skyRows - 1 - Int(below * 0.9 * Double(h))))
                let held = sky[mirror * w + col]
                c = mix(held, plain, 0.55 + 0.4 * min(1, below / (1 - horizon)))
                // The galaxy core's light on the plain.
                let spread = 0.03 + 0.5 * below
                let path = exp(-pow((x - 0.16) / spread, 2)) * exp(-below * 6)
                c = mix(c, Tint(r: 190, g: 170, b: 255), m.galaxy * 0.35 * path)
            }
            // The horizon itself: a fine thread of light.
            let edge = exp(-abs(y - horizon) * Double(h) / 1.4)
            c = mix(c, dawn, edge * 0.7 * m.glow * (0.4 + 0.6 * exp(-pow((x - 0.5) * 1.6, 2))))
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            let n = (Double(seed >> 40) / Double(1 << 24) - 0.5) * 2.4
            let idx = (row * w + col) * 4
            pixels[idx] = byte(c.r + n)
            pixels[idx + 1] = byte(c.g + n)
            pixels[idx + 2] = byte(c.b + n)
        }
    }
    let provider = CGDataProvider(data: Data(pixels) as CFData)!
    return CGImage(
        width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4,
        space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
        provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent
    )!
}

func write(_ image: CGImage, _ name: String) {
    let data = NSBitmapImageRep(cgImage: image).representation(using: .jpeg, properties: [.compressionFactor: 0.92])!
    try! data.write(to: art.appendingPathComponent(name))
}

for (name, moment) in moments {
    let image = render(moment)
    write(image, name)
    if name == "kense-plate-3.jpg" {
        write(image, "kense-tech.jpg")
    }
}
print("wrote galaxy plates")
