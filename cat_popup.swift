import Cocoa

let args = CommandLine.arguments
guard args.count >= 2 else { exit(1) }
let inputPath = args[1]

func collectImages(_ path: String) -> [String] {
    var isDir: ObjCBool = false
    guard FileManager.default.fileExists(atPath: path, isDirectory: &isDir) else { return [] }
    if isDir.boolValue {
        let entries = (try? FileManager.default.contentsOfDirectory(atPath: path)) ?? []
        let exts: Set<String> = ["png", "jpg", "jpeg", "gif", "tiff", "heic"]
        return entries
            .filter { exts.contains(($0 as NSString).pathExtension.lowercased()) }
            .map { (path as NSString).appendingPathComponent($0) }
    }
    return [path]
}
let imagePaths = collectImages(inputPath)
guard !imagePaths.isEmpty else { exit(1) }

let app = NSApplication.shared
app.setActivationPolicy(.accessory)

guard let screen = NSScreen.main else { exit(1) }
let screenFrame = screen.frame

// Render the source image into a tiny RGBA buffer once and sample from it.
// Avoids the full TIFF round-trip and bitmap rep copies that NSBitmapImageRep
// would do, which add up fast across many cats and many popups.
func sampleColors(fromCG cgImage: CGImage, maxCount: Int) -> [CGColor] {
    let fallback = [CGColor(red: 1.0, green: 0.95, blue: 0.7, alpha: 1.0)]
    let sampleW = 48
    let sampleH = 48
    let bytesPerRow = sampleW * 4
    var pixels = [UInt8](repeating: 0, count: sampleW * sampleH * 4)
    let cs = CGColorSpaceCreateDeviceRGB()
    let drew: Bool = pixels.withUnsafeMutableBufferPointer { buf -> Bool in
        guard let ctx = CGContext(data: buf.baseAddress,
                                  width: sampleW,
                                  height: sampleH,
                                  bitsPerComponent: 8,
                                  bytesPerRow: bytesPerRow,
                                  space: cs,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            return false
        }
        ctx.interpolationQuality = .medium
        ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: CGFloat(sampleW), height: CGFloat(sampleH)))
        return true
    }
    guard drew else { return fallback }

    var coords: [(Int, Int)] = []
    let step = 4
    for x in stride(from: step, to: sampleW, by: step) {
        for y in stride(from: step, to: sampleH, by: step) {
            coords.append((x, y))
        }
    }
    coords.shuffle()

    var found: [CGColor] = []
    for (x, y) in coords {
        let idx = (y * sampleW + x) * 4
        let aByte = pixels[idx + 3]
        if aByte < 153 { continue } // alpha < 0.6
        let a = CGFloat(aByte) / 255.0
        let invA = 1.0 / a
        let r = min(1.0, CGFloat(pixels[idx]) / 255.0 * invA)
        let g = min(1.0, CGFloat(pixels[idx + 1]) / 255.0 * invA)
        let b = min(1.0, CGFloat(pixels[idx + 2]) / 255.0 * invA)
        let lightness = (max(r, g, b) + min(r, g, b)) / 2
        if lightness < 0.12 || lightness > 0.96 { continue }
        let avg = (r + g + b) / 3
        let boost: CGFloat = 1.3
        let nr = max(0, min(1, avg + (r - avg) * boost))
        let ng = max(0, min(1, avg + (g - avg) * boost))
        let nb = max(0, min(1, avg + (b - avg) * boost))
        found.append(CGColor(red: nr, green: ng, blue: nb, alpha: 1.0))
        if found.count >= maxCount { break }
    }
    return found.isEmpty ? fallback : found
}


func sparkleCGImage() -> CGImage? {
    let size = 40
    let cs = CGColorSpaceCreateDeviceRGB()
    guard let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8,
                              bytesPerRow: 0, space: cs,
                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
    let cx = CGFloat(size) / 2, cy = CGFloat(size) / 2
    let r: CGFloat = CGFloat(size) / 2 - 1
    let inner = r * 0.28
    let path = CGMutablePath()
    path.move(to: CGPoint(x: cx, y: cy + r))
    path.addLine(to: CGPoint(x: cx + inner, y: cy + inner))
    path.addLine(to: CGPoint(x: cx + r, y: cy))
    path.addLine(to: CGPoint(x: cx + inner, y: cy - inner))
    path.addLine(to: CGPoint(x: cx, y: cy - r))
    path.addLine(to: CGPoint(x: cx - inner, y: cy - inner))
    path.addLine(to: CGPoint(x: cx - r, y: cy))
    path.addLine(to: CGPoint(x: cx - inner, y: cy + inner))
    path.closeSubpath()
    ctx.addPath(path)
    ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
    ctx.fillPath()
    return ctx.makeImage()
}
let sparkleTexture = sparkleCGImage()

// Window that never becomes key or main, so the cats don't steal focus
// from the user's active application when the popup appears.
final class NoActivateWindow: NSWindow {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

final class Cat {
    let imageView: NSImageView
    let emitter: CAEmitterLayer
    var position: CGPoint = .zero
    var velocity: CGPoint = .zero
    var rotation: CGFloat = 0          // radians
    var angularVelocity: CGFloat = 0   // radians per frame
    let halfWidth: CGFloat
    let halfHeight: CGFloat
    let maxSpeed: CGFloat

    init?(imagePath: String, maxImgWidth: CGFloat) {
        guard let nsImage = NSImage(contentsOfFile: imagePath) else { return nil }
        var rect = NSRect(origin: .zero, size: nsImage.size)
        guard let cgBase = nsImage.cgImage(forProposedRect: &rect, context: nil, hints: nil),
              cgBase.width > 0, cgBase.height > 0 else { return nil }
        let baseW = CGFloat(cgBase.width)
        let baseH = CGFloat(cgBase.height)
        let aspect = baseH / baseW
        let imgW = min(baseW, maxImgWidth)
        let imgH = imgW * aspect

        // Keep the image un-rotated; we apply rotation per-frame via the layer
        // transform so the cat can spin from collisions and momentum.
        let displayImage = NSImage(cgImage: cgBase, size: NSSize(width: imgW, height: imgH))
        let view = NSImageView(frame: NSRect(x: 0, y: 0, width: imgW, height: imgH))
        view.image = displayImage
        view.imageScaling = .scaleProportionallyUpOrDown
        view.wantsLayer = true
        view.layer?.masksToBounds = false
        imageView = view
        halfWidth = imgW / 2
        halfHeight = imgH / 2
        maxSpeed = CGFloat.random(in: 7.5...10.5)
        rotation = CGFloat.random(in: -0.4...0.4)
        angularVelocity = CGFloat.random(in: -0.025...0.025)

        let palette = sampleColors(fromCG: cgBase, maxCount: 5)
        let em = CAEmitterLayer()
        em.emitterShape = .point
        em.emitterSize = CGSize(width: imgW * 0.5, height: imgH * 0.5)
        em.renderMode = .additive
        let perCellRate: Float = 38.0 / Float(max(1, palette.count))
        em.emitterCells = palette.map { color in
            let cell = CAEmitterCell()
            cell.contents = sparkleTexture
            cell.birthRate = perCellRate
            cell.lifetime = 1.2
            cell.lifetimeRange = 0.4
            cell.velocity = 22
            cell.velocityRange = 18
            cell.emissionRange = .pi * 2
            cell.scale = 0.5
            cell.scaleRange = 0.35
            cell.scaleSpeed = -0.32
            cell.alphaSpeed = -0.7
            cell.spin = 1.5
            cell.spinRange = 4
            cell.color = color
            return cell
        }
        emitter = em
    }
}

// Spawn a small flock from a random edge.
let catCount = 6
var cats: [Cat] = []
let sides = ["bottom", "top", "left", "right"]
for _ in 0..<catCount {
    guard let path = imagePaths.randomElement(),
          let cat = Cat(imagePath: path, maxImgWidth: 180) else { continue }
    let side = sides.randomElement()!
    let offset = CGFloat.random(in: 0...60)
    let perpDrift = CGFloat.random(in: -1.5...1.5)
    let inwardSpeed = CGFloat.random(in: 5...9)
    switch side {
    case "bottom":
        let xLow = cat.halfWidth + 10
        let xHigh = max(xLow + 1, screenFrame.width - cat.halfWidth - 10)
        cat.position = CGPoint(x: CGFloat.random(in: xLow...xHigh),
                               y: -cat.halfHeight - offset)
        cat.velocity = CGPoint(x: perpDrift, y: inwardSpeed)
    case "top":
        let xLow = cat.halfWidth + 10
        let xHigh = max(xLow + 1, screenFrame.width - cat.halfWidth - 10)
        cat.position = CGPoint(x: CGFloat.random(in: xLow...xHigh),
                               y: screenFrame.height + cat.halfHeight + offset)
        cat.velocity = CGPoint(x: perpDrift, y: -inwardSpeed)
    case "left":
        let yLow = cat.halfHeight + 10
        let yHigh = max(yLow + 1, screenFrame.height - cat.halfHeight - 10)
        cat.position = CGPoint(x: -cat.halfWidth - offset,
                               y: CGFloat.random(in: yLow...yHigh))
        cat.velocity = CGPoint(x: inwardSpeed, y: perpDrift)
    default: // right
        let yLow = cat.halfHeight + 10
        let yHigh = max(yLow + 1, screenFrame.height - cat.halfHeight - 10)
        cat.position = CGPoint(x: screenFrame.width + cat.halfWidth + offset,
                               y: CGFloat.random(in: yLow...yHigh))
        cat.velocity = CGPoint(x: -inwardSpeed, y: perpDrift)
    }
    cats.append(cat)
}
guard !cats.isEmpty else { exit(1) }

let window = NoActivateWindow(
    contentRect: NSRect(origin: screenFrame.origin, size: screenFrame.size),
    styleMask: [.borderless],
    backing: .buffered,
    defer: false
)
window.isOpaque = false
window.backgroundColor = .clear
window.hasShadow = false
window.level = .floating
window.ignoresMouseEvents = true
window.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary]

let container = NSView(frame: NSRect(origin: .zero, size: screenFrame.size))
container.wantsLayer = true
container.layer?.masksToBounds = false
container.layer?.backgroundColor = NSColor.clear.cgColor
window.contentView = container

for cat in cats {
    container.addSubview(cat.imageView)
    container.layer?.addSublayer(cat.emitter)
}

window.orderFrontRegardless()

// Simulation parameters.
let totalDuration: TimeInterval = 6.5
let fadeStart: TimeInterval = 5.2
let seekStrength: CGFloat = 0.09
let separationWeight: CGFloat = 1.6
let separationRadius: CGFloat = 150
let maxForce: CGFloat = 0.5
let damping: CGFloat = 0.97
let angularDamping: CGFloat = 0.985
let maxAngularVelocity: CGFloat = 0.18
let collisionSpinCoefficient: CGFloat = 0.0019

let startTime = Date()
var fading = false

let timer = Timer(timeInterval: 1.0 / 60.0, repeats: true) { _ in
    let elapsed = Date().timeIntervalSince(startTime)
    let mouseScreen = NSEvent.mouseLocation
    let mouseLocal = CGPoint(x: mouseScreen.x - screenFrame.minX,
                             y: mouseScreen.y - screenFrame.minY)

    for cat in cats {
        var ax: CGFloat = 0
        var ay: CGFloat = 0

        // Seek the cursor.
        let dx = mouseLocal.x - cat.position.x
        let dy = mouseLocal.y - cat.position.y
        let d = max(0.001, hypot(dx, dy))
        let dirX = dx / d, dirY = dy / d
        ax += (dirX * cat.maxSpeed - cat.velocity.x) * seekStrength
        ay += (dirY * cat.maxSpeed - cat.velocity.y) * seekStrength

        // Avoid neighbors and pick up spin from glancing bumps.
        for other in cats where other !== cat {
            let dx2 = cat.position.x - other.position.x
            let dy2 = cat.position.y - other.position.y
            let d2 = hypot(dx2, dy2)
            if d2 < separationRadius && d2 > 0.1 {
                let strength = (separationRadius - d2) / separationRadius
                ax += (dx2 / d2) * separationWeight * strength
                ay += (dy2 / d2) * separationWeight * strength

                // Tangential component of relative velocity → spin.
                let tx = -dy2 / d2
                let ty = dx2 / d2
                let relVx = other.velocity.x - cat.velocity.x
                let relVy = other.velocity.y - cat.velocity.y
                let tangentSpeed = relVx * tx + relVy * ty
                cat.angularVelocity += tangentSpeed * collisionSpinCoefficient * strength
            }
        }

        // Cap the steering force.
        let fmag = hypot(ax, ay)
        if fmag > maxForce {
            ax *= maxForce / fmag
            ay *= maxForce / fmag
        }

        cat.velocity.x = (cat.velocity.x + ax) * damping
        cat.velocity.y = (cat.velocity.y + ay) * damping

        let speed = hypot(cat.velocity.x, cat.velocity.y)
        if speed > cat.maxSpeed {
            cat.velocity.x *= cat.maxSpeed / speed
            cat.velocity.y *= cat.maxSpeed / speed
        }

        cat.position.x += cat.velocity.x
        cat.position.y += cat.velocity.y

        // Angular momentum: damp and clamp, then integrate.
        cat.angularVelocity *= angularDamping
        if cat.angularVelocity > maxAngularVelocity {
            cat.angularVelocity = maxAngularVelocity
        } else if cat.angularVelocity < -maxAngularVelocity {
            cat.angularVelocity = -maxAngularVelocity
        }
        cat.rotation += cat.angularVelocity

        cat.imageView.frame.origin = CGPoint(
            x: cat.position.x - cat.halfWidth,
            y: cat.position.y - cat.halfHeight
        )

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        cat.imageView.layer?.transform = CATransform3DMakeRotation(cat.rotation, 0, 0, 1)
        cat.emitter.emitterPosition = cat.position
        CATransaction.commit()
    }

    if elapsed > fadeStart && !fading {
        fading = true
        for cat in cats { cat.emitter.birthRate = 0 }
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = totalDuration - fadeStart
            container.animator().alphaValue = 0.0
        })
    }

    if elapsed > totalDuration {
        exit(0)
    }
}
RunLoop.main.add(timer, forMode: .common)

app.run()
