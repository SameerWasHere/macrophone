import XCTest
@testable import MacrophoneKit

/// The jitter buffer against the arrivals a real link gives (Dec 8 2026). Sameer's phone at home:
/// "underruns 5 2 4 3 2 6 53 11 …" a session with "late 0 · gaps 0" — every packet came, in order,
/// and the buffer still ran dry: the packets came in bursts after short stalls. Here a minute of a
/// steady tone is sent 20 ms at a time through a link that jitters and stalls (the packets behind
/// a stall arrive together when it ends, as on one TCP connection), the speaker pulls 256 frames at
/// a time, and what comes out is counted: how often it ran dry, how much audio was thrown away,
/// how long the sound waited in the buffer, and whether anything clicked.
struct SoundLinkSim {
    struct Stall { var at: Double; var length: Double }
    struct Result {
        var underruns = 0
        var trimmedMs = 0
        /// Silence played after the sound had started, in ms.
        var silentMs = 0
        /// The buffer's share of the delay, median and p95 over the packets, in ms.
        var bufferMedianMs = 0
        var bufferP95Ms = 0
        /// Steps between one sample and the next no tone makes (a cut, a hard start or stop).
        var clicks = 0
        var packets = 0
    }

    var seconds = 60.0
    /// Each packet's own delay on the wire: `base` + up to `jitter`, in seconds.
    var base = 0.005
    var jitter = 0.010
    var stalls: [Stall] = []
    /// The Mac's capture settles a beat later after its first packets (its log: "Mac 30" in a
    /// session's first second, "Mac 51" from then on): every packet after `shiftAt` is this late.
    var shift = 0.0
    var shiftAt = 0.5
    var seed: UInt64 = 1

    /// Stalls every `every` seconds (± a third), each `length` (± a quarter) long.
    static func periodic(every: Double, length: Double, seconds: Double, seed: UInt64) -> [Stall] {
        var rng = Lcg(seed)
        var out: [Stall] = []
        var t = 1.0
        while t < seconds - 1 {
            out.append(Stall(at: t, length: length * (0.75 + 0.5 * rng.unit())))
            t += every * (0.67 + 0.66 * rng.unit())
        }
        return out
    }

    func run(_ make: () -> SoundJitter) -> Result {
        var j = make()
        var rng = Lcg(seed)
        let fpp = MacSound.framesPerPacket
        let rate = Double(MacSound.sampleRate)
        let count = Int(seconds / 0.02)
        // When each packet arrives: its own delay, never before the one ahead of it, and held to
        // the end of a stall it was sent into.
        var arrivals: [Double] = []
        var last = 0.0
        for i in 0..<count {
            let sent = Double(i) * 0.02
            var at = sent + base + jitter * rng.unit() + (sent >= shiftAt ? shift : 0)
            for s in stalls where at >= s.at && at < s.at + s.length { at = s.at + s.length }
            at = max(at, last)
            last = at
            arrivals.append(at)
        }
        var r = Result()
        var held: [Int] = []
        var phase = 0.0
        let step = 2 * Double.pi * 440 / rate
        var next = 0
        let pullFrames = 256
        var out = [Float](repeating: 0, count: pullFrames * 2)
        var started = false
        var before: Float = 0
        var t = 0.0
        let pullEvery = Double(pullFrames) / rate
        while t < seconds {
            while next < count, arrivals[next] <= t {
                var p = [Float](repeating: 0, count: fpp * 2)
                for k in 0..<fpp {
                    let v = Float(sin(phase)) * 0.5
                    p[k * 2] = v; p[k * 2 + 1] = v
                    phase += step
                }
                held.append(j.buffered)
                j.push(p, seq: next + 1, stream: 7, sampleTime: Int64(next * fpp), at: arrivals[next])
                next += 1
            }
            let n = out.withUnsafeMutableBufferPointer { j.pull(into: $0.baseAddress!, frames: pullFrames) }
            if n > 0 { started = true }
            if started { r.silentMs += (pullFrames - n) }
            for k in 0..<pullFrames {
                let v = out[k * 2]
                // The tone moves 0.029 a sample at most; a cut jumps further.
                if abs(v - before) > 0.08 { r.clicks += 1 }
                before = v
            }
            t += pullEvery
        }
        r.silentMs = r.silentMs * 1000 / MacSound.sampleRate
        r.underruns = j.stats.underruns
        r.trimmedMs = j.stats.trimmedFrames * 1000 / MacSound.sampleRate
        r.packets = j.stats.packets
        let h = held.sorted()
        if !h.isEmpty {
            r.bufferMedianMs = h[h.count / 2] * 1000 / MacSound.sampleRate
            r.bufferP95Ms = h[min(h.count - 1, h.count * 95 / 100)] * 1000 / MacSound.sampleRate
        }
        return r
    }
}

/// A small fixed generator: the same link every run.
struct Lcg {
    private var state: UInt64
    init(_ seed: UInt64) { state = seed &* 6364136223846793005 &+ 1442695040888963407 }
    mutating func unit() -> Double {
        state = state &* 6364136223846793005 &+ 1442695040888963407
        return Double(state >> 11) / Double(1 << 53)
    }
}

final class SoundJitterSimTests: XCTestCase {
    private func home() -> SoundJitter { MacSound.jitter(remote: false) }

    /// The links to hold up against, by name: each prints one line of numbers.
    static let links: [(name: String, sim: SoundLinkSim)] = {
        var calm = SoundLinkSim()
        calm.jitter = 0.012
        var settle = SoundLinkSim()
        settle.shift = 0.022
        var small = SoundLinkSim()
        small.stalls = SoundLinkSim.periodic(every: 2, length: 0.07, seconds: 60, seed: 3)
        small.shift = 0.022
        var medium = SoundLinkSim()
        medium.stalls = SoundLinkSim.periodic(every: 6, length: 0.10, seconds: 60, seed: 4)
        medium.shift = 0.022
        var big = SoundLinkSim()
        big.stalls = SoundLinkSim.periodic(every: 8, length: 0.20, seconds: 60, seed: 5)
        big.shift = 0.022
        var mixed = SoundLinkSim()
        mixed.stalls = (SoundLinkSim.periodic(every: 5, length: 0.08, seconds: 60, seed: 6)
            + SoundLinkSim.periodic(every: 21, length: 0.22, seconds: 60, seed: 7)).sorted { $0.at < $1.at }
        mixed.shift = 0.022
        mixed.jitter = 0.02
        return [("calm", calm), ("the capture settles 22 ms later", settle), ("70 ms stalls every 2 s", small),
                ("100 ms stalls every 6 s", medium), ("200 ms stalls every 8 s", big), ("80 ms and 220 ms stalls, mixed", mixed)]
    }()

    /// What the fixed 70 ms buffer did over the same links (run before it was changed), for the
    /// record: underruns · silence · thrown away · buffer median · clicks.
    ///   calm                              0 ·   0 ms ·   0 ms ·  61 ms ·  0
    ///   the capture settles 22 ms later   0 ·   0 ms ·   0 ms ·  40 ms ·  0
    ///   70 ms stalls every 2 s            5 ·  37 ms ·   0 ms ·  74 ms · 10
    ///   100 ms stalls every 6 s           2 ·  76 ms ·   0 ms · 102 ms ·  4
    ///   200 ms stalls every 8 s           8 · 947 ms · 864 ms ·  56 ms · 15
    ///   80 ms and 220 ms stalls, mixed    7 · 460 ms · 423 ms ·  81 ms · 14
    func testTheNumbersOverEachLink() {
        var all: [String: SoundLinkSim.Result] = [:]
        for (name, sim) in Self.links {
            let r = sim.run(home)
            all[name] = r
            print("[sound sim] \(name): underruns \(r.underruns) · silent \(r.silentMs) ms · trimmed \(r.trimmedMs) ms · buffer median \(r.bufferMedianMs) ms, p95 \(r.bufferP95Ms) ms · clicks \(r.clicks)")
            // Nothing ever clicks, whatever the link does, and the buffer's share stays inside
            // the floor plus the headroom.
            XCTAssertEqual(r.clicks, 0, name)
            XCTAssertLessThanOrEqual(r.bufferMedianMs, 130, name)
        }
        // A calm link costs nothing more than before.
        XCTAssertEqual(all["calm"]?.underruns, 0)
        XCTAssertLessThanOrEqual(all["calm"]?.bufferMedianMs ?? 999, 65)
        XCTAssertEqual(all["the capture settles 22 ms later"]?.underruns, 0)
        // Stalls the headroom covers no longer run it dry (5 and 2 before).
        XCTAssertEqual(all["70 ms stalls every 2 s"]?.underruns, 0)
        XCTAssertLessThanOrEqual(all["100 ms stalls every 6 s"]?.underruns ?? 9, 1)
        // Stalls it can't cover: no audio thrown away to get back (864 ms before), less silence.
        XCTAssertEqual(all["200 ms stalls every 8 s"]?.trimmedMs, 0)
        XCTAssertLessThan(all["200 ms stalls every 8 s"]?.silentMs ?? 9999, 700)
        XCTAssertLessThanOrEqual(all["80 ms and 220 ms stalls, mixed"]?.underruns ?? 9, 4)
    }

    /// Away from home: a deeper floor, more headroom, the same manners.
    func testAwayFromHome() {
        var sim = SoundLinkSim()
        sim.base = 0.04
        sim.jitter = 0.03
        sim.stalls = SoundLinkSim.periodic(every: 4, length: 0.12, seconds: 60, seed: 9)
        let r = sim.run { MacSound.jitter(remote: true) }
        print("[sound sim] away, 120 ms stalls every 4 s: underruns \(r.underruns) · silent \(r.silentMs) ms · trimmed \(r.trimmedMs) ms · buffer median \(r.bufferMedianMs) ms, p95 \(r.bufferP95Ms) ms · clicks \(r.clicks)")
        XCTAssertEqual(r.clicks, 0)
        XCTAssertLessThanOrEqual(r.underruns, 1)
        XCTAssertLessThanOrEqual(r.bufferMedianMs, 200)
    }
}
