import MacrophoneKit
import SwiftUI

/// The words travel (Delight, Nov 8 2026). As a dictation goes out, its first words lift off the
/// transcript and go to the place they're being sent — into the window that's showing, else into
/// the Dock icon they're going to, the way a window goes into the Dock on a Mac. When the Mac
/// says they landed, the icon catches them (`DockCatch`).
///
/// Dec 8 2026 (Sameer: "some fun we can have on how the text flies into the window … more of a
/// cool presentation … still relatively quick, but … a lot nicer"; it was one chip and two motes):
/// the words go one after another, each its own small glass pill, streaming along the curve
/// with a tail of dots (the trackpad's dots' family) behind the first; where they land, a ring
/// and a spray of dots burst, and a window they went into lights round its edge for a moment.
///
/// Drawn over the mic screen, taking no touch; built only for the 0.7 s of a flight and the half
/// second of its landing (nothing at rest). Not under Reduce Motion (the icon glows instead), not
/// in full screen, not where there's no Dock on screen to fly to (the Duo's inner screen) — the
/// catch then happens on the landing.
struct WordFlightLayer: View {
    /// This layout has a Dock or a window the words can be seen going into.
    var allowed: Bool
    /// The window on screen the words go into, when one shows (global).
    var window: CGRect?
    /// The Dock's pick: the icon they drop into when they go there.
    var selection: TargetRef

    @ObservedObject private var delight = Delight.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var flight: Trip?
    @State private var progress: CGFloat = 0
    @State private var burst: Burst?

    struct Trip: Equatable {
        var id: UUID
        var words: String
        var from: CGPoint
        var control: CGPoint
        var to: CGPoint
        var endScale: CGFloat
        /// The words, each on its own, and where each starts along the transcript's line.
        var parts: [String] { words.split(separator: " ").map(String.init) }
    }

    /// Where a flight ended: the ring and the spray at a Dock icon; a window answers with its
    /// own light instead, on its real outline.
    struct Burst: Equatable {
        var id: UUID
        var at: CGPoint
        var window: CGRect?
        var corner: CGFloat = 18
    }

    /// The window the words go into, as it really is on screen this moment: what shows of its
    /// picture, and its corner (Dec 8 2026, Sameer: "it doesn't always keep track of what the
    /// window's parameters are" — the light was drawn round the whole area the window sits in).
    private var windowNow: (rect: CGRect, corner: CGFloat)? {
        guard let window, window.width > 40, window.height > 40 else { return nil }
        if let real = WindowZoom.viewerPlace(in: window) {
            let shown = real.clip.intersection(real.picture)
            if shown.width > 40, shown.height > 40 { return (shown, real.corner) }
        }
        return (window, 18)
    }

    static let duration = 0.72
    /// The last word leaves this far into the flight.
    static let spread: CGFloat = 0.3

    var body: some View {
        GeometryReader { g in
            ZStack {
                if let f = flight {
                    let origin = g.frame(in: .global).origin
                    let shift = { (p: CGPoint) in CGPoint(x: p.x - origin.x, y: p.y - origin.y) }
                    let parts = f.parts
                    // The tail: dots along the curve behind the first word.
                    DotTail(progress: progress, from: shift(f.from), control: shift(f.control), to: shift(f.to))
                        .fill(LinearGradient(colors: MacOSLook.intelligence, startPoint: .leading, endPoint: .trailing))
                    ForEach(Array(parts.enumerated()), id: \.offset) { i, word in
                        chip(word)
                            .modifier(WordArc(progress: progress,
                                              delay: parts.count > 1 ? Self.spread * CGFloat(i) / CGFloat(parts.count - 1) : 0,
                                              from: shift(Self.start(of: i, in: parts, round: f.from)),
                                              control: shift(f.control), to: shift(f.to), endScale: f.endScale))
                    }
                }
                if let b = burst {
                    let origin = g.frame(in: .global).origin
                    if let w = b.window {
                        WindowAnswer(rect: w.offsetBy(dx: -origin.x, dy: -origin.y), corner: b.corner,
                                     from: CGPoint(x: b.at.x - origin.x, y: b.at.y - origin.y))
                            .id(b.id)
                    } else {
                        LandingBurst(at: CGPoint(x: b.at.x - origin.x, y: b.at.y - origin.y))
                            .id(b.id)
                    }
                }
            }
            .frame(width: g.size.width, height: g.size.height)
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .onChange(of: delight.leaving) { _, l in if let l { start(l) } }
    }

    private func chip(_ words: String) -> some View {
        Text(words)
            .font(.footnote.weight(.semibold))
            .foregroundStyle(Ink.ink)
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 9)
            .frame(height: 26)
            .background {
                Capsule().fill(.regularMaterial)
                    .overlay {
                        // The Thread's light round its edge (masked, so the GPU draws it).
                        AngularGradient(colors: MacOSLook.intelligence + [MacOSLook.intelligence[0]], center: .center)
                            .mask(Capsule().strokeBorder(lineWidth: 1.2))
                            .opacity(0.9)
                    }
            }
            .shadow(color: Color(red: 0.74, green: 0.51, blue: 0.95).opacity(0.35), radius: 8, y: 2)
    }

    /// Where a word lifts off: along the transcript's line in reading order, about where it was.
    static func start(of i: Int, in parts: [String], round from: CGPoint) -> CGPoint {
        let per: CGFloat = 7.2, gap: CGFloat = 20
        let widths = parts.map { CGFloat($0.count) * per + gap }
        let total = widths.reduce(0, +)
        let before = widths.prefix(i).reduce(0, +)
        // (Never off the screen's left: the line starts at the margin.)
        return CGPoint(x: max(from.x - total / 2, 14) + before + widths[i] / 2, y: from.y)
    }

    private func start(_ l: Delight.Leaving) {
        guard allowed, !reduceMotion, let to = destination(for: l), Self.onScreen(Delight.shared.wordsFrame) else {
            delight.flightSkipped()
            return
        }
        let w = Delight.shared.wordsFrame
        // Written over the window itself: nothing flies. The words sink into it where they are
        // (`SinkIntoWindow`, the view's own leaving) and the window answers as they arrive.
        if let win = windowNow, win.rect.intersects(w) {
            let id = l.id
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 200_000_000)
                guard delight.leaving?.id == id else { return }
                land(id: id, at: to.point)
                delight.flightArrived()
            }
            return
        }
        // From the transcript's first line, where the words were.
        let from = CGPoint(x: w.minX + min(w.width / 2, 110), y: w.minY + 18)
        // Down first, then curving in over the icon (a window going into the Dock) — never out
        // past the screen's side first, where an icon at the Dock's end would take it; into a
        // window, a shallow dip.
        let control = window != nil ? CGPoint(x: (from.x + to.point.x) / 2, y: min(from.y, to.point.y) - 40)
            : CGPoint(x: from.x + (to.point.x - from.x) * 0.3, y: from.y + (to.point.y - from.y) * 0.9)
        var t = Transaction(); t.disablesAnimations = true
        withTransaction(t) {
            progress = 0
            flight = Trip(id: l.id, words: l.words, from: from, control: control, to: to.point, endScale: to.scale)
        }
        let id = l.id
        // The next pass, so the chip is laid out at its start before it moves.
        Task { @MainActor in
            withAnimation(.timingCurve(0.42, 0.0, 0.58, 1.0, duration: Self.duration)) {
                progress = 1
            } completion: {
                guard flight?.id == id else { return }
                flight = nil
                land(id: id, at: to.point)
                delight.flightArrived()
            }
        }
    }

    /// The landing: a ring and a spray of dots where they went in, gone in half a second.
    private func land(id: UUID, at p: CGPoint) {
        var t = Transaction(); t.disablesAnimations = true
        // (Measured now, not when they left: the window may have settled since.)
        let win = windowNow
        withTransaction(t) { burst = Burst(id: id, at: p, window: win?.rect, corner: win?.corner ?? 18) }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: win != nil ? 1_150_000_000 : 650_000_000)
            if burst?.id == id { burst = nil }
        }
    }

    /// Where they go: into the window showing, else into the pick's icon on the Dock (only when
    /// that's where they're going, and the icon is on screen).
    private func destination(for l: Delight.Leaving) -> (point: CGPoint, scale: CGFloat)? {
        if let w = windowNow?.rect {
            return (CGPoint(x: w.midX, y: w.minY + w.height * 0.45), 0.55)
        }
        guard l.target == nil || l.target == selection, let icon = DockSpot.shared.pick, Self.onScreen(icon), icon.width > 4 else { return nil }
        return (CGPoint(x: icon.midX, y: icon.midY), 0.16)
    }

    private static func onScreen(_ r: CGRect) -> Bool {
        guard r.width > 1, r.height > 1 else { return false }
        let screens = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.screen.bounds }
        let bounds = screens.first ?? CGRect(x: 0, y: 0, width: 1000, height: 2000)
        return bounds.insetBy(dx: -4, dy: -4).contains(CGPoint(x: r.midX, y: r.midY))
    }
}

/// A point along a quadratic curve.
private func arc(_ t: CGFloat, _ from: CGPoint, _ control: CGPoint, _ to: CGPoint) -> CGPoint {
    let u = 1 - t
    return CGPoint(x: u * u * from.x + 2 * u * t * control.x + t * t * to.x,
                   y: u * u * from.y + 2 * u * t * control.y + t * t * to.y)
}

/// One word along the curve. It leaves `delay` into the flight (so the words go one after
/// another and land one after another), lifts with a small swell as it goes, shrinks mostly at
/// the end (as it drops in) and fades in its last fifth.
private struct WordArc: ViewModifier, Animatable {
    var progress: CGFloat
    var delay: CGFloat
    var from: CGPoint
    var control: CGPoint
    var to: CGPoint
    var endScale: CGFloat

    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    func body(content: Content) -> some View {
        let raw = min(1, max(0, (progress - delay) / (1 - WordFlightLayer.spread)))
        // Its own ease: slow off the line, quick through the middle, in gently.
        let t = raw * raw * (3 - 2 * raw)
        let p = arc(t, from, control, to)
        let swell = 1 + 0.14 * sin(min(1, raw / 0.3) * .pi)
        let scale = (1 - (1 - endScale) * t * t) * swell
        let fadeIn = min(1, progress / 0.06)
        let fadeOut = t < 0.8 ? 1 : max(0, 1 - (t - 0.8) / 0.2)
        content
            .scaleEffect(scale)
            .opacity(Double(fadeIn * fadeOut))
            .position(p)
    }
}

/// The tail: dots strung along the curve behind the first word, smaller the further back, all
/// of them going as the words arrive.
private struct DotTail: Shape {
    var progress: CGFloat
    var from: CGPoint
    var control: CGPoint
    var to: CGPoint

    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let raw = min(1, max(0, progress / (1 - WordFlightLayer.spread)))
        let lead = raw * raw * (3 - 2 * raw)
        let going = progress < 0.8 ? 1 : max(0, 1 - (progress - 0.8) / 0.2)
        let count = 18
        for k in 1...count {
            let t = lead - CGFloat(k) * 0.036
            guard t > 0 else { break }
            let r = 2.7 * (1 - CGFloat(k) / CGFloat(count + 1)) * going
            guard r > 0.3 else { continue }
            let p = arc(t, from, control, to)
            path.addEllipse(in: CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2))
        }
        return path
    }
}

/// The window takes the words (Dec 8 2026, Sameer: "smoother, cooler looking, more refined" — it
/// was a ring, a spray of dots and a flash round the whole area). One quiet answer on the
/// window's own outline: a soft wave of light opens from where they went in and washes out to
/// its edges, and the edge itself glows up and lets go.
private struct WindowAnswer: View {
    var rect: CGRect
    var corner: CGFloat
    var from: CGPoint
    @State private var wave = false
    @State private var lit = false
    @State private var gone = false

    var body: some View {
        let colors = MacOSLook.intelligence
        let ring = AngularGradient(colors: colors + [colors[0]], center: .center)
        let shape = RoundedRectangle(cornerRadius: corner, style: .continuous)
        // Far enough to pass the furthest corner.
        let reach = 2 * max(hypot(from.x - rect.minX, from.y - rect.minY), hypot(from.x - rect.maxX, from.y - rect.maxY),
                            hypot(from.x - rect.minX, from.y - rect.maxY), hypot(from.x - rect.maxX, from.y - rect.minY))
        ZStack {
            // The wave, kept inside the window.
            Wave(t: wave ? 1 : 0, reach: reach, ring: ring)
                .position(from)
                .mask { shape.frame(width: rect.width, height: rect.height).position(x: rect.midX, y: rect.midY) }
            // The edge: a soft glow and a fine line, on the window's real outline.
            ZStack {
                shape.strokeBorder(ring, lineWidth: 5).blur(radius: 7).opacity(0.75)
                shape.strokeBorder(ring, lineWidth: 1.5)
            }
            .frame(width: rect.width, height: rect.height)
            .position(x: rect.midX, y: rect.midY)
            .opacity(gone ? 0 : lit ? 1 : 0)
        }
        .onAppear {
            withAnimation(.timingCurve(0.2, 0.7, 0.3, 1, duration: 0.85)) { wave = true }
            withAnimation(.easeOut(duration: 0.16)) { lit = true }
            withAnimation(.easeInOut(duration: 0.7).delay(0.28)) { gone = true }
        }
    }
}

/// The wave itself: a soft band of light whose radius grows (its softness stays the same from
/// the first frame — scaled up from small it began as a hard thin ring).
private struct Wave: View, Animatable {
    var t: CGFloat
    var reach: CGFloat
    var ring: AngularGradient

    var animatableData: CGFloat {
        get { t }
        set { t = newValue }
    }

    var body: some View {
        let d = max(60, reach * 1.08 * t)
        Circle()
            .strokeBorder(ring, lineWidth: min(34, d / 2))
            .frame(width: d, height: d)
            .blur(radius: 20)
            .opacity(0.55 * Double(1 - t) * Double(min(1, t / 0.08)))
            .frame(width: 1, height: 1)
    }
}

/// The words written over a window, leaving: they draw together toward it, soften and are gone —
/// into the window, not off the screen.
struct SinkIntoWindow: ViewModifier {
    var amount: CGFloat
    var anchor = UnitPoint(x: 0.5, y: 0.45)

    func body(content: Content) -> some View {
        content
            .scaleEffect(1 - 0.5 * amount, anchor: anchor)
            .blur(radius: 7 * amount)
            .opacity(1 - Double(amount))
    }
}

/// Where the words went in at a Dock icon: a ring opens and goes, a spray of dots leaves it.
private struct LandingBurst: View {
    var at: CGPoint
    @State private var go = false

    var body: some View {
        let colors = MacOSLook.intelligence
        let far: CGFloat = 26
        ZStack {
            Circle()
                .strokeBorder(AngularGradient(colors: colors + [colors[0]], center: .center), lineWidth: 2)
                .frame(width: 28, height: 28)
                .scaleEffect(go ? far / 12 : 0.3)
                .opacity(go ? 0 : 0.9)
                .position(at)
            ForEach(0..<12, id: \.self) { i in
                let a = Double(i) / 12 * 2 * .pi + 0.26
                let r = i.isMultiple(of: 2) ? far : far * 0.68
                Circle()
                    .fill(colors[i % colors.count])
                    .frame(width: i.isMultiple(of: 3) ? 5 : 3.5)
                    .offset(x: go ? CGFloat(cos(a)) * r : 0, y: go ? CGFloat(sin(a)) * r : 0)
                    .opacity(go ? 0 : 1)
                    .position(at)
            }
        }
        .onAppear { withAnimation(.easeOut(duration: 0.55)) { go = true } }
    }
}

/// The Dock icon's catch (Delight, Nov 8 2026): when the words land, the pick's icon dips under
/// their weight, hops and settles, a glow of the Thread's light behind it; when they don't, it
/// shakes its head, as a Mac's login field does. While an app opens on the Mac from here
/// (`PlaceOption.Kind.opening`), its icon bounces the way a Mac's Dock does while an app launches.
/// Reduce Motion: the glow alone; the launch keeps its spinner.
struct DockCatch: ViewModifier {
    var selected: Bool
    var opening: Bool

    @ObservedObject private var catches = DockCatches.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// The values the last catch was made with (keyframes read them when the trigger moves).
    @State private var trigger = 0
    @State private var ok = true
    @State private var launchHop: CGFloat = 0
    @State private var launching: Task<Void, Never>?

    struct Values {
        var hop: CGFloat = 0
        var squash: CGFloat = 1
        var shake: CGFloat = 0
        var glow: Double = 0
    }

    func body(content: Content) -> some View {
        let still = reduceMotion
        let landed = ok
        content
            .offset(y: -launchHop)
            .keyframeAnimator(initialValue: Values(), trigger: trigger) { c, v in
                c
                    .background {
                        Circle()
                            .fill(AngularGradient(colors: MacOSLook.intelligence + [MacOSLook.intelligence[0]], center: .center))
                            .blur(radius: 9)
                            .scaleEffect(1.15)
                            .opacity(v.glow)
                    }
                    .scaleEffect(x: 2 - v.squash, y: v.squash, anchor: .bottom)
                    .offset(x: v.shake, y: -v.hop)
            } keyframes: { _ in
                KeyframeTrack(\.squash) {
                    CubicKeyframe(still || !landed ? 1 : 0.86, duration: 0.08)
                    SpringKeyframe(still || !landed ? 1 : 1.05, duration: 0.16, spring: .snappy)
                    SpringKeyframe(1, duration: 0.3, spring: .bouncy)
                }
                KeyframeTrack(\.hop) {
                    LinearKeyframe(0, duration: 0.08)
                    CubicKeyframe(still || !landed ? 0 : 10, duration: 0.16)
                    CubicKeyframe(0, duration: 0.17)
                    CubicKeyframe(still || !landed ? 0 : 3, duration: 0.1)
                    CubicKeyframe(0, duration: 0.1)
                }
                KeyframeTrack(\.shake) {
                    let k: CGFloat = still || landed ? 0 : 1
                    CubicKeyframe(-7 * k, duration: 0.05)
                    CubicKeyframe(6 * k, duration: 0.07)
                    CubicKeyframe(-4.5 * k, duration: 0.07)
                    CubicKeyframe(3 * k, duration: 0.07)
                    CubicKeyframe(-1.5 * k, duration: 0.07)
                    CubicKeyframe(0, duration: 0.07)
                }
                KeyframeTrack(\.glow) {
                    CubicKeyframe(landed ? 0.85 : 0, duration: 0.16)
                    CubicKeyframe(landed ? 0.6 : 0, duration: 0.2)
                    CubicKeyframe(0, duration: 0.45)
                }
            }
            .onChange(of: catches.event) { _, e in
                guard selected, let e else { return }
                ok = e.ok
                trigger = e.seq
            }
            .onChange(of: opening, initial: true) { _, on in launch(on) }
            .onDisappear { launching?.cancel() }
    }

    /// The launch bounce: up quickly, down falling, again and again until the app is open.
    private func launch(_ on: Bool) {
        launching?.cancel()
        guard on, !reduceMotion else {
            withAnimation(.easeIn(duration: 0.2)) { launchHop = 0 }
            return
        }
        launching = Task { @MainActor in
            // Never past the 20 s an app counts as opening (`AppModel.isOpening`), even if nothing
            // redraws the Dock to say it's done.
            let until = Date().addingTimeInterval(20)
            while !Task.isCancelled, Date() < until {
                withAnimation(.timingCurve(0.2, 0.7, 0.4, 1, duration: 0.28)) { launchHop = 14 }
                try? await Task.sleep(nanoseconds: 280_000_000)
                withAnimation(.timingCurve(0.6, 0, 0.8, 0.3, duration: 0.26)) { launchHop = 0 }
                try? await Task.sleep(nanoseconds: 420_000_000)
            }
        }
    }
}
