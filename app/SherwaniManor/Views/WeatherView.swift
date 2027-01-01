import SwiftUI

/// The weather, moving in front of the house on Home, in the house's own white-sketch style.
///
/// - Rain: fine streaks at three depths, leaning with the wind, landing on the street with a ring.
/// - Snow: flakes that sway as they fall and settle on the street for a moment.
/// - Hail: quick pellets that bounce where they land.
/// - Lightning: a bolt off to one side of the house, and the sky flashing.
/// - Fog: soft banks drifting slowly across the street.
/// - Wind: gusts sweeping past, with a few bits blown along.
/// - Clouds: soft puffs drifting over the roof; overcast skies darken the top.
/// - Sun: a warm glow in the corner with slow rays.
/// - Stars, on a clear night: twinkling above and beside the house, and now and then a shooting star.
///
/// All of it is one Canvas with the drops placed once, so it is the same each launch and costs a
/// handful of strokes a frame. With Reduce Motion on, the weather stands still.
struct WeatherView: View {
    let effect: WeatherEffect
    var fadeEdges = false

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Off while Home is out of sight, so the weather doesn't keep drawing behind other screens.
    @State private var isVisible = false

    var body: some View {
        let scene = WeatherScene.make(effect)
        TimelineView(.animation(minimumInterval: effect.isLively ? 1.0 / 60 : 1.0 / 30,
                                paused: reduceMotion || !isVisible)) { context in
            // A fixed moment when the weather stands still, so it looks the same each time.
            let time = reduceMotion ? 1.3 : context.date.timeIntervalSinceReferenceDate
            Canvas { canvas, size in
                guard size.width > 0, size.height > 0 else { return }
                scene.draw(in: &canvas, size: size, time: time)
            }
        }
        .mask {
            if fadeEdges {
                GeometryReader { panel in
                    let size = panel.size
                    let width = HouseEdgeFade.width(in: size)
                    LinearGradient(stops: ramp(width, along: size.width), startPoint: .leading, endPoint: .trailing)
                        .mask(LinearGradient(stops: ramp(width, along: size.height), startPoint: .top, endPoint: .bottom))
                }
            } else {
                LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.1)],
                               startPoint: .top, endPoint: .bottom)
            }
        }
        .onAppear { isVisible = true }
        .onDisappear { isVisible = false }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .transition(.opacity)
    }

    /// Sample the grid's smooth fade at both ends of an axis. The mask stays
    /// fixed while the weather moves and never covers the model or its controls.
    private func ramp(_ width: CGFloat, along length: CGFloat) -> [Gradient.Stop] {
        let span = width / max(1, length)
        let edge = (0...8).map { index -> Gradient.Stop in
            let t = Float(index) / 8
            return .init(color: .black.opacity(Double(HouseEdgeFade.opacity(t))), location: CGFloat(t) * span)
        }
        return edge + edge.reversed().map { .init(color: $0.color, location: 1 - $0.location) }
    }
}

// MARK: - Scene

/// Everything for one kind of weather, placed once and kept.
private struct WeatherScene {
    let effect: WeatherEffect
    var rain: [Particle] = []
    var snow: [Particle] = []
    var hail: [Particle] = []
    var clouds: [Cloud] = []
    var fog: [FogBank] = []
    var gusts: [Gust] = []
    var debris: [Particle] = []
    var stars: [Star] = []

    @MainActor private static var cache: [WeatherEffect: WeatherScene] = [:]

    @MainActor static func make(_ effect: WeatherEffect) -> WeatherScene {
        if let scene = cache[effect] { return scene }
        var scene = WeatherScene(effect: effect)
        if let amount = effect.rain { scene.rain = Particle.make(Rain.Style(amount).count, seed: 0x4A11) }
        if let amount = effect.snow { scene.snow = Particle.make(Snow.count(amount), seed: 0x5A0F) }
        if effect.hail { scene.hail = Particle.make(Hail.count, seed: 0x4A1E) }
        if let amount = effect.clouds { scene.clouds = Cloud.make(Clouds.count(amount)) }
        if effect.fog { scene.fog = FogBank.make() }
        if effect.wind {
            scene.gusts = Gust.make()
            scene.debris = Particle.make(Wind.debrisCount, seed: 0x1EAF)
        }
        if effect.stars { scene.stars = Star.make() }
        cache[effect] = scene
        return scene
    }

    /// Back to front: the sky, clouds, lightning, fog, wind, then whatever is falling.
    func draw(in canvas: inout GraphicsContext, size: CGSize, time: TimeInterval) {
        if effect.sun { Sun.draw(in: &canvas, size: size, time: time) }
        if effect.stars { Stars.draw(stars, in: &canvas, size: size, time: time) }
        if let amount = effect.clouds { Clouds.draw(clouds, amount: amount, in: &canvas, size: size, time: time) }
        if effect.lightning { Lightning.draw(in: &canvas, size: size, time: time) }
        if effect.fog { Fog.draw(fog, in: &canvas, size: size, time: time) }
        if effect.wind { Wind.draw(gusts, debris: debris, in: &canvas, size: size, time: time) }
        if effect.rain != nil || effect.snow != nil || effect.hail {
            // What falls comes out of the sky softly rather than from the picture's hard top edge.
            canvas.drawLayer { layer in
                layer.clipToLayer { mask in
                    mask.fill(Path(CGRect(origin: .zero, size: size)), with: .linearGradient(
                        Gradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.16)]),
                        startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)))
                }
                if let amount = effect.rain { Rain.draw(rain, amount: amount, in: &layer, size: size, time: time) }
                if effect.hail { Hail.draw(hail, in: &layer, size: size, time: time) }
                if let amount = effect.snow { Snow.draw(snow, amount: amount, in: &layer, size: size, time: time) }
            }
        }
        if let amount = effect.rain, amount == .heavy {
            Soft.groundHaze(in: &canvas, size: size, opacity: 0.05)
        }
    }
}

// MARK: - Shared pieces

/// How far from the camera something is.
private enum Depth: Int, CaseIterable {
    case far, middle, near

    /// Where on the picture something of this depth lands, as a share of its height: nearer things
    /// land lower, nearer the viewer.
    var landing: ClosedRange<Double> {
        switch self { case .far: 0.80...0.88; case .middle: 0.86...0.93; case .near: 0.92...0.985 }
    }

    func pick<T>(_ far: T, _ middle: T, _ near: T) -> T {
        switch self { case .far: far; case .middle: middle; case .near: near }
    }
}

/// Something that falls or blows: where across it starts, where in its cycle it is, where it lands,
/// and a spare random number for its own sway.
private struct Particle {
    let x: Double
    let phase: Double
    let landing: Double
    let wobble: Double
    let depth: Depth

    static func make(_ count: Int, seed: UInt64) -> [Particle] {
        var random = SeededRandom(seed: seed)
        return (0..<count).map { _ in
            // Half far away, a third in the middle, the rest near.
            let pick = Double.random(in: 0..<1, using: &random)
            let depth: Depth = pick < 0.5 ? .far : pick < 0.83 ? .middle : .near
            return Particle(x: .random(in: 0...1, using: &random),
                            phase: .random(in: 0..<1, using: &random),
                            landing: .random(in: depth.landing, using: &random),
                            wobble: .random(in: 0...1, using: &random),
                            depth: depth)
        }
    }

    /// How far into its cycle the particle is, in seconds.
    func local(_ time: TimeInterval, period: Double) -> Double {
        (time / period + phase).truncatingRemainder(dividingBy: 1) * period
    }

    /// Where it starts across the picture, widened by the run of the slant so the wind doesn't leave
    /// one edge bare.
    func start(width: Double, run: Double) -> Double { x * (width + run) - run }
}

private enum Soft {
    /// A soft round light, faded to nothing at its edge, stretched to an ellipse.
    static func blob(in canvas: inout GraphicsContext, center: CGPoint, radiusX: Double, radiusY: Double,
                     color: Color, opacity: Double) {
        guard radiusX > 0, radiusY > 0, opacity > 0 else { return }
        var blob = canvas
        blob.translateBy(x: center.x, y: center.y)
        blob.scaleBy(x: radiusX / radiusY, y: 1)
        blob.fill(Path(ellipseIn: CGRect(x: -radiusY, y: -radiusY, width: radiusY * 2, height: radiusY * 2)),
                  with: .radialGradient(Gradient(colors: [color.opacity(opacity), color.opacity(0)]),
                                        center: .zero, startRadius: 0, endRadius: radiusY))
    }

    /// A faint pale wash over the street.
    static func groundHaze(in canvas: inout GraphicsContext, size: CGSize, opacity: Double) {
        let band = CGRect(x: 0, y: size.height * 0.6, width: size.width, height: size.height * 0.4)
        canvas.fill(Path(band), with: .linearGradient(
            Gradient(colors: [Palette.text.opacity(0), Palette.text.opacity(opacity)]),
            startPoint: CGPoint(x: 0, y: band.minY), endPoint: CGPoint(x: 0, y: band.maxY)))
    }
}

// MARK: - Rain

private enum Rain {
    struct Style {
        var count: Int
        var speed: Double
        var length: Double
        var opacity: Double
        /// Sideways drift for each point of fall.
        var slant: Double

        init(_ amount: WeatherEffect.Amount) {
            switch amount {
            case .light: (count, speed, length, opacity, slant) = (60, 0.85, 0.8, 0.75, 0.10)
            case .steady: (count, speed, length, opacity, slant) = (120, 1, 1, 0.9, 0.16)
            case .heavy: (count, speed, length, opacity, slant) = (220, 1.2, 1.35, 1, 0.22)
            }
        }
    }

    static let splashTime = 0.26

    static func draw(_ drops: [Particle], amount: WeatherEffect.Amount, in canvas: inout GraphicsContext,
                     size: CGSize, time: TimeInterval) {
        let style = Style(amount)
        let run = style.slant * size.height
        for depth in Depth.allCases {
            var streaks = Path()
            // Rings that have just opened, and rings fading out: two strokes rather than one per ring.
            var freshRings = Path()
            var fadingRings = Path()
            let length = depth.pick(7.0, 12, 20) * style.length
            let speed = depth.pick(430.0, 620, 860) * style.speed
            let splash = depth.pick(0.0, 7, 12)
            for drop in drops where drop.depth == depth {
                let landing = drop.landing * size.height
                let fall = (landing + length) / speed
                let local = drop.local(time, period: fall + splashTime)
                let x0 = drop.start(width: size.width, run: run)
                if local < fall {
                    let head = -length + local * speed
                    let tail = max(head - length, -length)
                    streaks.move(to: CGPoint(x: x0 + style.slant * tail, y: tail))
                    streaks.addLine(to: CGPoint(x: x0 + style.slant * head, y: head))
                } else if splash > 0 {
                    // A ring that opens and fades where the drop hits the street.
                    let progress = (local - fall) / splashTime
                    let width = splash * (0.35 + 0.65 * progress)
                    let ring = CGRect(x: x0 + style.slant * landing - width / 2, y: landing - width * 0.14,
                                      width: width, height: width * 0.28)
                    if progress < 0.5 { freshRings.addEllipse(in: ring) } else { fadingRings.addEllipse(in: ring) }
                }
            }
            let opacity = depth.pick(0.16, 0.26, 0.38) * style.opacity
            let width = depth.pick(0.6, 0.9, 1.3)
            canvas.stroke(streaks, with: .color(Palette.text.opacity(opacity)),
                          style: StrokeStyle(lineWidth: width, lineCap: .round))
            canvas.stroke(freshRings, with: .color(Palette.text.opacity(opacity * 0.9)), lineWidth: width * 0.8)
            canvas.stroke(fadingRings, with: .color(Palette.text.opacity(opacity * 0.4)), lineWidth: width * 0.8)
        }
    }
}

// MARK: - Snow

private enum Snow {
    /// How long a flake lies on the street before it melts away.
    static let restTime = 1.6
    static let drift = 0.08

    static func count(_ amount: WeatherEffect.Amount) -> Int {
        switch amount { case .light: 55; case .steady: 140; case .heavy: 230 }
    }

    static func draw(_ flakes: [Particle], amount: WeatherEffect.Amount, in canvas: inout GraphicsContext,
                     size: CGSize, time: TimeInterval) {
        let pace = amount == .heavy ? 1.15 : amount == .light ? 0.9 : 1
        let run = drift * size.height
        for depth in Depth.allCases {
            var falling = Path()
            var settled = Path()
            let radius = depth.pick(0.9, 1.5, 2.4)
            let speed = depth.pick(26.0, 40, 58) * pace
            let sway = depth.pick(5.0, 9, 14)
            for flake in flakes where flake.depth == depth {
                let landing = flake.landing * size.height
                let fall = (landing + radius * 2) / speed
                let local = flake.local(time, period: fall + restTime)
                let y = local < fall ? -radius * 2 + local * speed : landing
                // Each flake sways at its own pace; once down it stays where it landed.
                let swayTime = local < fall ? time : time - (local - fall)
                let x = flake.start(width: size.width, run: run) + drift * y
                    + sway * sin(swayTime * (1.1 + 1.5 * flake.wobble) + flake.phase * 2 * .pi)
                let dot = CGRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2)
                if local < fall { falling.addEllipse(in: dot) } else { settled.addEllipse(in: dot) }
            }
            let opacity = depth.pick(0.35, 0.55, 0.8)
            // Near flakes are a touch out of focus, as they would be through a lens.
            canvas.drawLayer { layer in
                if depth == .near { layer.addFilter(.blur(radius: 0.9)) }
                layer.fill(falling, with: .color(Palette.text.opacity(opacity)))
                layer.fill(settled, with: .color(Palette.text.opacity(opacity * 0.45)))
            }
        }
    }
}

// MARK: - Hail

private enum Hail {
    static let count = 100
    static let bounceTime = 0.42
    static let slant = 0.06

    static func draw(_ stones: [Particle], in canvas: inout GraphicsContext, size: CGSize, time: TimeInterval) {
        let run = slant * size.height
        for depth in Depth.allCases {
            var falling = Path()
            var bouncing = Path()
            let radius = depth.pick(0.8, 1.2, 1.7)
            let length = depth.pick(3.0, 5, 7)
            let speed = depth.pick(650.0, 850, 1050)
            let hop = depth.pick(3.0, 6, 9)
            for stone in stones where stone.depth == depth {
                let landing = stone.landing * size.height
                let fall = (landing + length) / speed
                let local = stone.local(time, period: fall + bounceTime)
                let x0 = stone.start(width: size.width, run: run)
                if local < fall {
                    // Fast enough to blur into a short dash.
                    let head = -length + local * speed
                    falling.move(to: CGPoint(x: x0 + slant * (head - length), y: head - length))
                    falling.addLine(to: CGPoint(x: x0 + slant * head, y: head))
                } else {
                    // One hop off the street, a little onward.
                    let t = (local - fall) / bounceTime
                    let x = x0 + slant * landing + 7 * t * (stone.wobble < 0.5 ? -1 : 1)
                    let y = landing - 4 * hop * t * (1 - t)
                    bouncing.addEllipse(in: CGRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2))
                }
            }
            let opacity = depth.pick(0.35, 0.55, 0.8)
            canvas.stroke(falling, with: .color(Palette.text.opacity(opacity)),
                          style: StrokeStyle(lineWidth: radius * 2, lineCap: .round))
            canvas.fill(bouncing, with: .color(Palette.text.opacity(opacity * 0.7)))
        }
    }
}

// MARK: - Lightning

private enum Lightning {
    /// About half of each seven-second spell has a strike.
    static let spell = 7.0

    static func draw(in canvas: inout GraphicsContext, size: CGSize, time: TimeInterval) {
        let index = Int(floor(time / spell))
        var random = SeededRandom(seed: UInt64(bitPattern: Int64(index)) &* 0x9E37_79B9_7F4A_7C15)
        guard Double.random(in: 0..<1, using: &random) < 0.55 else { return }
        let strike = Double.random(in: 0.5...(spell - 1.5), using: &random)
        let since = time - Double(index) * spell - strike
        guard since >= 0, since < 0.7 else { return }
        // A first flick, a short dark, then the main flash fading out.
        func pulse(_ start: Double, _ length: Double, _ peak: Double) -> Double {
            let t = since - start
            guard t >= 0, t < length else { return 0 }
            return peak * (1 - t / length)
        }
        let brightness = max(pulse(0, 0.09, 0.6), pulse(0.13, 0.55, 1))
        guard brightness > 0 else { return }

        canvas.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Palette.text.opacity(0.12 * brightness)))

        // The bolt comes down beside the house, not through it, and stops at the horizon.
        let left = Double.random(in: 0..<1, using: &random) < 0.5
        let x0 = size.width * (left ? Double.random(in: 0.04...0.15, using: &random)
                                    : Double.random(in: 0.84...0.95, using: &random))
        let bottom = size.height * Double.random(in: 0.40...0.52, using: &random)
        let lean = Double.random(in: -0.15...0.15, using: &random)
        let steps = 10
        var bolt = Path()
        var point = CGPoint(x: x0, y: -4)
        bolt.move(to: point)
        var fork: CGPoint?
        for step in 1...steps {
            let y = -4 + (bottom + 4) * Double(step) / Double(steps)
            let x = point.x + Double.random(in: -9...9, using: &random) + lean * (bottom / Double(steps))
            point = CGPoint(x: x, y: y)
            bolt.addLine(to: point)
            if step == 4 { fork = point }
        }
        var branch = Path()
        if let fork {
            branch.move(to: fork)
            var tip = fork
            let outward = left ? 1.0 : -1.0
            for _ in 0..<4 {
                tip = CGPoint(x: tip.x + outward * Double.random(in: 3...10, using: &random),
                              y: tip.y + Double.random(in: 7...13, using: &random))
                branch.addLine(to: tip)
            }
        }
        let glow = StrokeStyle(lineWidth: 6, lineCap: .round, lineJoin: .round)
        let core = StrokeStyle(lineWidth: 1.4, lineCap: .round, lineJoin: .round)
        canvas.stroke(bolt, with: .color(Palette.text.opacity(0.16 * brightness)), style: glow)
        canvas.stroke(bolt, with: .color(Palette.text.opacity(0.95 * brightness)), style: core)
        canvas.stroke(branch, with: .color(Palette.text.opacity(0.6 * brightness)),
                      style: StrokeStyle(lineWidth: 0.9, lineCap: .round, lineJoin: .round))
    }
}

// MARK: - Clouds

private struct Cloud {
    /// Height of its middle, as a share of the picture's.
    let y: Double
    let width: Double
    /// Points a second.
    let speed: Double
    let start: Double
    /// Each puff's place and size as shares of the cloud's width.
    let puffs: [(dx: Double, dy: Double, radius: Double)]

    static func make(_ count: Int) -> [Cloud] {
        var random = SeededRandom(seed: 0xC10D)
        return (0..<count).map { index in
            let puffs = (0..<5).map { _ -> (Double, Double, Double) in
                let dx = Double.random(in: 0.12...0.88, using: &random)
                // Bigger and higher in the middle, like a heap.
                let middle = 1 - abs(dx - 0.5) * 2
                return (dx, -0.10 * middle + .random(in: -0.03...0.03, using: &random),
                        0.17 + 0.13 * middle + .random(in: -0.02...0.02, using: &random))
            }
            return Cloud(y: .random(in: 0.03...0.2, using: &random),
                         width: .random(in: 90...170, using: &random),
                         speed: .random(in: 4...10, using: &random),
                         // Spread out evenly, so they don't bunch up.
                         start: (Double(index) + .random(in: 0...0.6, using: &random)) / Double(count),
                         puffs: puffs)
        }
    }
}

private enum Clouds {
    static func count(_ amount: WeatherEffect.Amount) -> Int {
        switch amount { case .light: 3; case .steady: 5; case .heavy: 7 }
    }

    static func draw(_ clouds: [Cloud], amount: WeatherEffect.Amount, in canvas: inout GraphicsContext,
                     size: CGSize, time: TimeInterval) {
        if amount == .heavy {
            // Overcast: a low pale lid over the top of the picture.
            let lid = CGRect(x: 0, y: 0, width: size.width, height: size.height * 0.35)
            canvas.fill(Path(lid), with: .linearGradient(
                Gradient(colors: [Palette.text.opacity(0.06), Palette.text.opacity(0)]),
                startPoint: .zero, endPoint: CGPoint(x: 0, y: lid.maxY)))
        }
        let opacity = amount == .heavy ? 0.1 : amount == .steady ? 0.085 : 0.07
        for cloud in clouds {
            // Drifts left to right and comes round again once it has gone off the edge.
            let track = size.width + cloud.width * 2
            let x = (cloud.start * track + time * cloud.speed).truncatingRemainder(dividingBy: track) - cloud.width
            for puff in cloud.puffs {
                let radius = puff.radius * cloud.width
                Soft.blob(in: &canvas,
                          center: CGPoint(x: x + puff.dx * cloud.width, y: cloud.y * size.height + puff.dy * cloud.width),
                          radiusX: radius, radiusY: radius * 0.72, color: Palette.text, opacity: opacity)
            }
        }
    }
}

// MARK: - Fog

private struct FogBank {
    let x: Double
    let y: Double
    /// Shares of the picture's width and points.
    let width: Double
    let height: Double
    let opacity: Double
    /// Radians a second, for its slow drift to and fro.
    let pace: Double
    let phase: Double

    static func make() -> [FogBank] {
        var random = SeededRandom(seed: 0xF06)
        return (0..<7).map { index in
            FogBank(x: .random(in: 0.1...0.9, using: &random),
                    // Thicker and more of it lower down, near the street.
                    y: 0.3 + 0.65 * Double(index) / 6,
                    width: .random(in: 0.45...0.75, using: &random),
                    height: .random(in: 16...34, using: &random),
                    opacity: .random(in: 0.06...0.11, using: &random),
                    pace: .random(in: 0.05...0.13, using: &random),
                    phase: .random(in: 0...(2 * .pi), using: &random))
        }
    }
}

private enum Fog {
    static func draw(_ banks: [FogBank], in canvas: inout GraphicsContext, size: CGSize, time: TimeInterval) {
        Soft.groundHaze(in: &canvas, size: size, opacity: 0.07)
        for bank in banks {
            let x = size.width * (bank.x + 0.2 * sin(time * bank.pace + bank.phase))
            Soft.blob(in: &canvas, center: CGPoint(x: x, y: size.height * bank.y),
                      radiusX: size.width * bank.width, radiusY: bank.height,
                      color: Palette.text, opacity: bank.opacity)
        }
    }
}

// MARK: - Wind

private struct Gust {
    let y: Double
    let length: Double
    let amplitude: Double
    let wavelength: Double
    let speed: Double
    let period: Double
    let phase: Double
    let opacity: Double

    static func make() -> [Gust] {
        var random = SeededRandom(seed: 0x6057)
        return (0..<7).map { _ in
            Gust(y: .random(in: 0.15...0.9, using: &random),
                 length: .random(in: 90...170, using: &random),
                 amplitude: .random(in: 3...8, using: &random),
                 wavelength: .random(in: 90...160, using: &random),
                 speed: .random(in: 340...480, using: &random),
                 period: .random(in: 2.6...4.4, using: &random),
                 phase: .random(in: 0..<1, using: &random),
                 opacity: .random(in: 0.4...0.6, using: &random))
        }
    }
}

private enum Wind {
    static let debrisCount = 12

    static func draw(_ gusts: [Gust], debris: [Particle], in canvas: inout GraphicsContext,
                     size: CGSize, time: TimeInterval) {
        for gust in gusts {
            let local = (time / gust.period + gust.phase).truncatingRemainder(dividingBy: 1) * gust.period
            let head = local * gust.speed - 10
            let tail = head - gust.length
            guard tail < size.width else { continue }
            // A wavy line sweeping left to right, brightest at its head.
            let points = (0...12).map { i -> CGPoint in
                let x = tail + gust.length * Double(i) / 12
                return CGPoint(x: x, y: size.height * gust.y
                                  + gust.amplitude * sin(2 * .pi * x / gust.wavelength + gust.phase * 6))
            }
            for (part, fade) in [(0...4, 0.2), (4...8, 0.5), (8...12, 1.0)] {
                var line = Path()
                line.addLines(Array(points[part]))
                canvas.stroke(line, with: .color(Palette.text.opacity(gust.opacity * fade)),
                              style: StrokeStyle(lineWidth: 1.2, lineCap: .round, lineJoin: .round))
            }
        }
        // Bits of leaf and grit blown along, bobbing as they go.
        var bits = Path()
        for bit in debris {
            let speed = 120 + 140 * bit.wobble
            let track = size.width + 40
            let x = (bit.x * track + time * speed).truncatingRemainder(dividingBy: track) - 20
            let y = size.height * (0.35 + 0.6 * bit.phase) + 8 * sin(time * (2 + 3 * bit.wobble) + bit.x * 9)
            let radius = bit.depth.pick(0.8, 1.1, 1.5)
            bits.addEllipse(in: CGRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2))
        }
        canvas.fill(bits, with: .color(Palette.text.opacity(0.4)))
    }
}

// MARK: - Sun

private enum Sun {
    /// Warm, so it reads as sunlight on the app's grey.
    static let light = Color(hex: 0xFFD58A)

    static func draw(in canvas: inout GraphicsContext, size: CGSize, time: TimeInterval) {
        let center = CGPoint(x: size.width * 0.9, y: -size.height * 0.08)
        let breathe = 0.92 + 0.08 * sin(time * 0.5)
        Soft.blob(in: &canvas, center: center, radiusX: size.height * 0.8, radiusY: size.height * 0.8,
                  color: light, opacity: 0.16 * breathe)
        Soft.blob(in: &canvas, center: center, radiusX: size.height * 0.22, radiusY: size.height * 0.22,
                  color: light, opacity: 0.22 * breathe)
        // Long faint rays fanning down and to the left, turning a little.
        let sweep = 0.05 * sin(time * 0.15)
        for ray in 0..<6 {
            let angle = (0.58 + 0.17 * Double(ray)) * .pi + sweep
            let length = size.height * (ray.isMultiple(of: 2) ? 1.25 : 0.95)
            let spread = 0.022
            var wedge = Path()
            wedge.move(to: center)
            wedge.addLine(to: CGPoint(x: center.x + cos(angle - spread) * length, y: center.y + sin(angle - spread) * length))
            wedge.addLine(to: CGPoint(x: center.x + cos(angle + spread) * length, y: center.y + sin(angle + spread) * length))
            wedge.closeSubpath()
            let shimmer = 0.75 + 0.25 * sin(time * 0.4 + Double(ray) * 1.7)
            let end = CGPoint(x: center.x + cos(angle) * length, y: center.y + sin(angle) * length)
            canvas.fill(wedge, with: .linearGradient(
                Gradient(colors: [light.opacity(0.11 * shimmer), light.opacity(0)]),
                startPoint: center, endPoint: end))
        }
    }
}

// MARK: - Stars

private struct Star {
    let x: Double
    let y: Double
    let radius: Double
    let brightness: Double
    let pace: Double
    let phase: Double

    /// In the sky over the roof and beside the house, never in front of it.
    static func make() -> [Star] {
        var random = SeededRandom(seed: 0x57A2)
        return (0..<56).map { _ in
            let region = Double.random(in: 0..<1, using: &random)
            let (x, y): (Double, Double) = switch region {
            case ..<0.5: (.random(in: 0.02...0.98, using: &random), .random(in: 0.05...0.12, using: &random))
            case ..<0.75: (.random(in: 0.02...0.16, using: &random), .random(in: 0.11...0.4, using: &random))
            default: (.random(in: 0.82...0.98, using: &random), .random(in: 0.11...0.4, using: &random))
            }
            return Star(x: x, y: y, radius: .random(in: 0.6...1.5, using: &random),
                        brightness: .random(in: 0.45...0.95, using: &random),
                        pace: .random(in: 0.8...2.2, using: &random),
                        phase: .random(in: 0...(2 * .pi), using: &random))
        }
    }
}

private enum Stars {
    /// A shooting star in about half of each fifteen-second spell.
    static let spell = 15.0

    static func draw(_ stars: [Star], in canvas: inout GraphicsContext, size: CGSize, time: TimeInterval) {
        for star in stars {
            let twinkle = 0.55 + 0.45 * sin(time * star.pace + star.phase)
            let center = CGPoint(x: star.x * size.width, y: star.y * size.height)
            let opacity = star.brightness * twinkle
            canvas.fill(Path(ellipseIn: CGRect(x: center.x - star.radius, y: center.y - star.radius,
                                               width: star.radius * 2, height: star.radius * 2)),
                        with: .color(Palette.text.opacity(opacity)))
            if star.radius > 1.3 {
                // The brightest few glint.
                var glint = Path()
                let reach = star.radius * 3.5
                glint.move(to: CGPoint(x: center.x - reach, y: center.y))
                glint.addLine(to: CGPoint(x: center.x + reach, y: center.y))
                glint.move(to: CGPoint(x: center.x, y: center.y - reach))
                glint.addLine(to: CGPoint(x: center.x, y: center.y + reach))
                canvas.stroke(glint, with: .color(Palette.text.opacity(opacity * 0.35)), lineWidth: 0.5)
            }
        }

        let index = Int(floor(time / spell))
        var random = SeededRandom(seed: UInt64(bitPattern: Int64(index)) &* 0xD1B5_4A32_D192_ED03)
        guard Double.random(in: 0..<1, using: &random) < 0.5 else { return }
        let when = Double.random(in: 1...(spell - 2), using: &random)
        let since = time - Double(index) * spell - when
        let duration = 0.6
        guard since >= 0, since < duration else { return }
        let start = CGPoint(x: size.width * .random(in: 0.25...0.95, using: &random),
                            y: size.height * .random(in: 0.06...0.1, using: &random))
        let travel = 150.0
        let t = since / duration
        let head = CGPoint(x: start.x - travel * t, y: start.y + travel * 0.35 * t)
        let tail = CGPoint(x: head.x + 46, y: head.y - 16)
        var streak = Path()
        streak.move(to: tail)
        streak.addLine(to: head)
        canvas.stroke(streak, with: .linearGradient(
            Gradient(colors: [Palette.text.opacity(0), Palette.text.opacity(0.85 * (1 - t))]),
            startPoint: tail, endPoint: head), style: StrokeStyle(lineWidth: 1.1, lineCap: .round))
    }
}

// MARK: - Randomness

/// A small repeatable random source (SplitMix64), so every launch has the same weather.
private struct SeededRandom: RandomNumberGenerator {
    var state: UInt64

    init(seed: UInt64) { state = seed }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

#Preview("Weather over the house") {
    let conditions = ["lightning-rainy", "snowy", "hail", "fog", "windy-variant", "sunny", "clear-night", "cloudy"]
    ScrollView {
        VStack(spacing: 12) {
            ForEach(conditions, id: \.self) { condition in
                ZStack(alignment: .bottomLeading) {
                    Palette.background
                    if let effect = WeatherSummary.effect(condition) { WeatherView(effect: effect) }
                    Text(condition).font(.caption).foregroundStyle(Palette.secondary).padding(8)
                }
                .frame(height: 303)
            }
        }
    }
}
