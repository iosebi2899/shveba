import simd

/// Matches `Drop` in Water.metal.
struct DropInstance {
    var center: SIMD2<Float>
    var radius: SIMD2<Float>
    var taper: Float
    var pad: Float = 0
}

/// Condensation on a cold pane: beads form and grow, and now and then one gets heavy enough to
/// run, drinking the beads in its way and leaving a clear trail. Lengths are in screen heights.
struct DropSimulation {
    static let capacity = 1400

    private struct Drop {
        var position: SIMD2<Float>
        var radius: Float
        var target: Float
        var delay: Float
        var speed: Float = 0
        var phase: Float = 0
        var isRunning = false
        var nextBead: Float = 0
        /// Width against height, so no two beads are the same circle.
        var squash: Float = 1
    }

    private let aspect: Float
    private let isRaining: Bool
    private var drops: [Drop] = []
    private var random = SystemRandomNumberGenerator()
    private var time: Float = 0
    private var nextRun: Float = 3

    /// `frontDelay` gives the moment the opening wave reaches a distance from the center.
    init(aspect: Float, isStill: Bool, isRaining: Bool, frontDelay: (Float) -> Float) {
        self.aspect = aspect
        self.isRaining = isRaining
        guard isRaining else { return }
        if isStill { nextRun = .infinity }
        drops.reserveCapacity(Self.capacity)
        for (count, sizes) in [(34, 0.013...0.027), (150, 0.0055...0.011), (620, 0.0016...0.0042)] as [(Int, ClosedRange<Float>)] {
            for _ in 0..<count { place(sizes, delay: frontDelay) }
        }
    }

    mutating func step(_ dt: Float) {
        guard isRaining else { return }
        time += dt
        if time > nextRun {
            nextRun = time + .random(in: 1.0...2.6, using: &random)
            startRun()
        }
        for i in drops.indices {
            if drops[i].delay > 0 { drops[i].delay -= dt; continue }
            drops[i].radius += (drops[i].target - drops[i].radius) * min(1, dt * 2.4)
        }
        for i in drops.indices.reversed() where drops[i].isRunning { run(i, dt) }
        drops.removeAll { $0.target <= 0 || $0.position.y > 1.08 }
        if drops.count < 760 { place(0.0016...0.007) { _ in 0 } }
    }

    /// Writes every drop for the height field, and only the running ones for the trails.
    func write(drops out: UnsafeMutablePointer<DropInstance>, trails: UnsafeMutablePointer<DropInstance>) -> (drops: Int, trails: Int) {
        var count = 0, running = 0
        for drop in drops where drop.delay <= 0 && count < Self.capacity {
            let stretch = min(0.55, drop.speed * 2.2)
            out[count] = DropInstance(
                center: drop.position - SIMD2(0, drop.radius * stretch * 0.6),
                radius: SIMD2(drop.radius * (1 - stretch * 0.16) * drop.squash, drop.radius * (1 + stretch) / drop.squash),
                taper: stretch * 0.9 + min(0.16, drop.radius * 7))
            count += 1
            if drop.isRunning, running < 64 {
                trails[running] = DropInstance(center: drop.position - SIMD2(0, drop.radius * 0.5), radius: SIMD2(drop.radius * 0.78, drop.radius * 0.95), taper: 0)
                running += 1
            }
        }
        return (count, running)
    }

    private mutating func place(_ sizes: ClosedRange<Float>, delay: (Float) -> Float) {
        for _ in 0..<12 {
            let position = SIMD2(Float.random(in: 0...aspect, using: &random), .random(in: 0...1, using: &random))
            let radius = Float.random(in: sizes, using: &random)
            // Only fine mist settles behind the date and the footer, so the text stays easy to read.
            let isBehindText = abs(position.x - aspect / 2) < 0.24 && (position.y > 0.72 || abs(position.y - 0.118) < 0.035)
            guard !(isBehindText && radius > 0.004) else { continue }
            guard !drops.contains(where: { simd_distance($0.position, position) < ($0.target + radius) * 1.15 }) else { continue }
            let wait = delay(simd_distance(position, SIMD2(aspect / 2, 0.5)))
            drops.append(Drop(position: position, radius: 0, target: radius, delay: wait + .random(in: 0...1.6, using: &random),
                              squash: .random(in: 0.92...1.13, using: &random)))
            return
        }
    }

    private mutating func startRun() {
        let ready = drops.indices.filter { !drops[$0].isRunning && drops[$0].radius > 0.012 && drops[$0].position.y < 0.6
            && abs(drops[$0].position.x - aspect / 2) > 0.24 }
        guard let i = ready.randomElement(using: &random) else { return }
        drops[i].isRunning = true
        drops[i].target = max(drops[i].target, 0.017)
        drops[i].phase = .random(in: 0...6, using: &random)
        drops[i].nextBead = drops[i].position.y + 0.03
    }

    private mutating func run(_ i: Int, _ dt: Float) {
        var drop = drops[i]
        // Water sticks and slips, so the pace never settles.
        let slip = 0.5 + 0.5 * sin(time * 1.3 + drop.phase) * sin(time * 0.7 + drop.phase * 2)
        drop.speed += ((0.03 + 0.20 * slip) * (drop.target / 0.02) - drop.speed) * min(1, dt * 1.8)
        drop.position += SIMD2(sin(drop.position.y * 34 + drop.phase) * 0.10 * drop.speed, drop.speed) * dt

        for j in drops.indices where j != i && drops[j].target > 0 && drops[j].delay <= 0 {
            let other = drops[j]
            guard simd_distance(other.position, drop.position) < drop.radius + other.radius * 0.7, other.target <= drop.target else { continue }
            let volume = drop.target * drop.target * drop.target + other.radius * other.radius * other.radius
            drop.target = min(0.034, pow(volume, 1 / 3))
            drop.position.x += (other.position.x - drop.position.x) * 0.10 * min(1, other.radius / drop.radius)
            drops[j].target = 0
            drops[j].isRunning = false
        }
        if drop.position.y > drop.nextBead {
            drop.nextBead = drop.position.y + .random(in: 0.018...0.06, using: &random)
            let size = drop.radius * Float.random(in: 0.12...0.30, using: &random)
            let offset = SIMD2(drop.radius * .random(in: -0.35...0.35, using: &random), -drop.radius * 1.7)
            drops.append(Drop(position: drop.position + offset, radius: size, target: size, delay: 0))
            drop.target = max(0.011, drop.target * 0.992)
        }
        drops[i] = drop
    }
}
