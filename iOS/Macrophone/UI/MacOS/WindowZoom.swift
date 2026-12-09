import SwiftUI
import UIKit

// The window's picture flies between the desktop and the window view (Nov 7 2026, round 4).
// Opening used to scale the whole window view — its header, key row and page row — down into the
// card and grow it back out, so for a few frames there were two title bars and two pictures on
// screen, and Done left a tiny key row inside the card. Now only the picture moves, as a window
// does out of App Exposé: it lifts off the card (or the Dock icon), flies to where the window
// view shows it — at the zoom and spot the viewer will open it at — and the view's chrome fades
// in round it at its own size; Done fades the chrome first and flies the picture home.

/// One picture in flight: where it's clipped (the card's picture, or the viewer's visible part)
/// and where the whole picture lies (larger than the clip when the viewer is zoomed in).
struct WindowZoomPlace: Equatable {
    var clip: CGRect
    var picture: CGRect
    var corner: CGFloat
    var opacity: Double = 1

    /// A picture shown whole in a rect (the card, aspect-fit already).
    static func whole(_ r: CGRect, corner: CGFloat) -> WindowZoomPlace {
        WindowZoomPlace(clip: r, picture: r, corner: corner)
    }
}

@MainActor
final class WindowZoom: ObservableObject {
    static let shared = WindowZoom()

    @Published private(set) var image: UIImage?
    @Published private(set) var place: WindowZoomPlace?
    /// Out of the Dock's icon and back into it, the picture pours as a Mac's window does — the
    /// genie (Dec 8 2026). It flew straight and shrank, as it still does to the desktop's card.
    @Published private(set) var genie: Genie?
    /// The card's own picture waits under the flying one.
    @Published private(set) var cardHidden = false
    /// An open's flight is under way and the window view stays hidden until it's most of the way.
    @Published private(set) var holdsPanel = false
    /// Done's flight: the view keeps its header while it fades, so its picture doesn't jump.
    @Published private(set) var leaving = false
    /// The hidden window view, once faded out, is drawn tiny: still drawn (its first frame on an
    /// open costs nothing), but no longer over the desktop — XCUITest finds hidden elements on
    /// the iOS 27 simulator and took the card and the Dock under it as covered.
    @Published private(set) var panelParked = true
    private var parkTask: Task<Void, Never>?
    private var generation = 0
    /// The open's flight has somewhere to go.
    private var aimed = false
    /// The window came out of the Dock's icon: Done puts it back there.
    private var openedFromIcon = false
    /// Where that icon was when the window came out of it: Done pours it back there. (While the
    /// window shows, the Dock under it is laid out elsewhere, and its icon's place then was
    /// where the pour went — past the Dock, Dec 8 2026.)
    private var iconHome: CGRect?

    var flying: Bool { place != nil || genie != nil }

    /// The window view came or went: it's unparked at once, parked once it has faded out.
    func panelChanged(shown: Bool) {
        parkTask?.cancel()
        if shown {
            var t = Transaction()
            t.disablesAnimations = true
            withTransaction(t) { panelParked = false }
            return
        }
        parkTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 600_000_000)
            guard let self, !Task.isCancelled else { return }
            var t = Transaction()
            t.disablesAnimations = true
            withTransaction(t) { self.panelParked = true }
        }
    }

    // MARK: Open

    /// The card was tapped: the picture lifts off it now, before the window view exists.
    func liftFromCard(image: UIImage?, card: CGRect?) {
        guard let image, let card, card.width > 1 else { return }
        start(image: image, at: .whole(card, corner: DesktopWindowLook.corner))
        cardHidden = true
        holdsPanel = true
        openedFromIcon = false
        // The window may wait for the Mac (back from the background): the picture goes back.
        let g = generation
        after(1.2, g) { if !self.aimed { self.finish() } }
    }

    /// The window view is up: fly to its picture. Opened from somewhere other than the card (the
    /// Dock's second tap, a widget, a hook), the flight starts at the Dock's icon when it's on
    /// screen, else the card when it's drawn; nowhere to start from, the view only fades.
    func opened(image: UIImage?, area: CGRect, compact: Bool) {
        if place == nil {
            guard let image else { return }
            if let icon = DockSpot.shared.pick, Self.onScreen(icon), icon.width > 1,
               let t = DockSpot.shared.watchedAt, t.timeIntervalSinceNow > -1.5 {
                openedFromIcon = true
                iconHome = icon
                pour(image: image, icon: icon, window: Self.estimate(image: image.size, area: area, compact: compact), opening: true)
                holdsPanel = true
                let g = generation
                // The viewer, once it has laid out with its header, is where it lands exactly.
                after(0.05, g) { if let real = Self.viewerPlace(in: area) { self.genie?.window = real } }
                after(0.34, g) { withAnimation(Motion.press) { self.holdsPanel = false } }
                after(Genie.opens + 0.03, g) { self.finish() }
                return
            } else if let card = DesktopWindowSpot.shared.frame, Self.onScreen(card) {
                openedFromIcon = false
                start(image: image, at: .whole(card, corner: DesktopWindowLook.corner))
                cardHidden = true
            } else { return }
            holdsPanel = true
        }
        let g = generation
        guard let image = self.image else { return }
        aimed = true
        // A first aim from the layout the view is known to have; the viewer itself, once it has
        // laid out with its header, corrects it in flight (the spring keeps its speed).
        let aim = Self.estimate(image: image.size, area: area, compact: compact)
        withAnimation(Motion.settle) { place = aim }
        after(0.05, g) {
            if let real = Self.viewerPlace(in: area) { withAnimation(Motion.settle) { self.place = real } }
        }
        // Most of the way: the view's chrome fades in round the picture, then the picture gives
        // way to the view's own (the same pixels: the viewer holds the kept picture).
        after(0.28, g) { withAnimation(Motion.press) { self.holdsPanel = false } }
        // (Soon after: the Mac's first frame lands about half a second in, and anything new on it
        // would show double under a picture still fading.)
        after(0.38, g) { withAnimation(Motion.press) { self.place?.opacity = 0 } }
        after(0.5, g) { self.finish() }
    }

    // MARK: Done

    /// The view is going: measured as it was on screen (before it lays out again without its
    /// header), its chrome fades and the picture flies home — into the Dock's icon when the open
    /// came from there and it's on screen, else into the card.
    func closing(image: UIImage?, area: CGRect, compact: Bool, fromCard: Bool) {
        guard let image else { return }
        let home: WindowZoomPlace
        if !fromCard, openedFromIcon, let icon = iconHome ?? DockSpot.shared.pick, Self.onScreen(icon), icon.width > 1 {
            let from = Self.viewerPlace(in: area) ?? Self.estimate(image: image.size, area: area, compact: compact)
            pour(image: image, icon: icon, window: from, opening: false)
            leaving = true
            let g = generation
            after(0.35, g) { self.leaving = false }
            after(Genie.closes + 0.03, g) { self.finish() }
            return
        } else if let card = DesktopWindowSpot.shared.frame, Self.onScreen(card) {
            // The card shows the same picture whole, aspect-fit in its own shape.
            let r = Self.fit(image.size, in: card)
            home = .whole(r, corner: DesktopWindowLook.corner)
            cardHidden = true
        } else { return }
        let from = Self.viewerPlace(in: area) ?? Self.estimate(image: image.size, area: area, compact: compact)
        start(image: image, at: from)
        leaving = true
        let g = generation
        withAnimation(Motion.settle) { place = home }
        after(0.35, g) { self.leaving = false }
        after(0.42, g) { self.finish() }
    }

    // MARK: The flight

    private func start(image: UIImage, at p: WindowZoomPlace) {
        generation &+= 1
        aimed = false
        var t = Transaction()
        t.disablesAnimations = true
        withTransaction(t) {
            self.image = image
            self.place = p
        }
    }

    /// The genie's flight begins: between the Dock's icon and the window's place.
    private func pour(image: UIImage, icon: CGRect, window: WindowZoomPlace, opening: Bool) {
        generation &+= 1
        aimed = true
        var t = Transaction()
        t.disablesAnimations = true
        withTransaction(t) {
            self.image = image
            self.place = nil
            self.genie = Genie(icon: icon, window: window, opening: opening)
        }
    }

    private func finish() {
        var t = Transaction()
        t.disablesAnimations = true
        aimed = false
        withTransaction(t) {
            image = nil
            place = nil
            genie = nil
            cardHidden = false
            holdsPanel = false
            leaving = false
        }
    }

    /// Ends any flight at once (the mic opening, Reduce Motion turned on, the layout changing).
    func cancel() {
        generation &+= 1
        finish()
    }

    private func after(_ s: Double, _ g: Int, _ work: @escaping @MainActor () -> Void) {
        DispatchQueue.main.asyncAfter(deadline: .now() + s) { [weak self] in
            guard let self, self.generation == g else { return }
            work()
        }
    }

    // MARK: Geometry

    private static func onScreen(_ r: CGRect) -> Bool {
        let screen = (UIApplication.shared.connectedScenes.first as? UIWindowScene)?.screen.bounds ?? UIScreen.main.bounds
        return screen.contains(r)
    }

    /// A picture of this size, whole and centred in a rect — the viewer's own rule (Nov 9 2026:
    /// one place, `ViewerScrollView.fittedRect`), so a flight lands on the viewer's pixels.
    static func fit(_ size: CGSize, in r: CGRect) -> CGRect {
        let f = ViewerScrollView.fittedRect(size, in: r)
        return f == .zero ? r : f
    }

    /// Where the window view puts its picture, from its known layout (`WatchPanel`: a 4 pt
    /// breath, the header, the row gap, then the bezel), its foot where the viewer at rest ends:
    /// fitted whole in that room, as the viewer opens every picture.
    static func estimate(image: CGSize, area: CGRect, compact: Bool) -> WindowZoomPlace {
        // (The window runs to the panel's sides — Nov 9 2026.)
        let inset: CGFloat = 0
        let top = area.minY + 4 + WatchLook.header + (compact ? 6 : 8) + WatchLook.bezelWidth
        let foot = viewerPlace(in: area).map { $0.clip.maxY } ?? (area.maxY - 60)
        let clip = CGRect(x: area.minX + inset, y: top, width: max(1, area.width - 2 * inset), height: max(1, foot - top))
        return WindowZoomPlace(clip: clip, picture: fit(image, in: clip), corner: WatchLook.screen)
    }

    /// The window view's viewer as it is now: what of it shows, and where the whole picture lies
    /// at its zoom and scroll — so the flight lands on exactly the pixels it hands over to.
    static func viewerPlace(in area: CGRect) -> WindowZoomPlace? {
        guard let window = (UIApplication.shared.connectedScenes.first as? UIWindowScene)?.keyWindow else { return nil }
        var best: (ViewerScrollView, CGRect)?
        func walk(_ v: UIView) {
            if let s = v as? ViewerScrollView, s.window != nil, !s.isHidden {
                let r = s.convert(s.bounds, to: nil)
                if r.intersects(area), r.width * r.height > (best.map { $0.1.width * $0.1.height } ?? 0) { best = (s, r) }
                return
            }
            v.subviews.forEach(walk)
        }
        walk(window)
        // (A parked view measures tiny: no use. The Duo's side page is under half the screen's
        // width — round 3: the book's and the open screen's flights started "from nowhere".)
        guard let (viewer, clip) = best, clip.width > min(area.width / 2, 200), clip.height > 1,
              let content = viewer.delegate?.viewForZooming?(in: viewer) else { return nil }
        let picture = content.convert(content.bounds, to: nil)
        guard picture.width > 1, picture.height > 1 else { return nil }
        // The window's own corners, at the zoom it shows at (Nov 8 2026): the flight lands on
        // the clipped picture's shape, and the card's 12 pt corner opens into it.
        return WindowZoomPlace(clip: clip, picture: picture, corner: viewer.pictureCorner * viewer.zoomScale)
    }

    /// The picture the viewer found by `viewerPlace` shows now (its displayed video frame, else
    /// its image), for a flight read ahead of the change (round 3).
    static func viewerPicture(in area: CGRect) -> UIImage? {
        guard let window = (UIApplication.shared.connectedScenes.first as? UIWindowScene)?.keyWindow else { return nil }
        var best: (ViewerScrollView, CGRect)?
        func walk(_ v: UIView) {
            if let s = v as? ViewerScrollView, s.window != nil, !s.isHidden {
                let r = s.convert(s.bounds, to: nil)
                if r.intersects(area), r.width * r.height > (best.map { $0.1.width * $0.1.height } ?? 0) { best = (s, r) }
                return
            }
            v.subviews.forEach(walk)
        }
        walk(window)
        return best?.0.pictureNow()
    }
}

// MARK: - The genie

/// One pour between the Dock's icon and the window's place (global points).
struct Genie: Equatable {
    static let opens: TimeInterval = 0.5
    static let closes: TimeInterval = 0.44
    let id = UUID()
    var icon: CGRect
    var window: WindowZoomPlace
    var opening: Bool
}

/// The picture as a stack of thin strips, each placed every frame: the rows nearest the icon lead
/// into it and the rest follow down the funnel their edges make — a Mac's genie. Strips of one
/// picture (`contentsRect`), so a frame moves layers and draws nothing.
final class GenieView: UIView {
    private static let rows = 160
    private var strips: [CALayer] = []
    /// The funnel's outline, smooth: the strips are cut to it (square-ended, their sides stepped).
    private let outline = CAShapeLayer()
    private var link: CADisplayLink?
    private var run: Genie?
    private var began: CFTimeInterval = 0

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        isAccessibilityElement = false
        for _ in 0..<Self.rows {
            let l = CALayer()
            l.contentsGravity = .resize
            l.isHidden = true
            layer.addSublayer(l)
            strips.append(l)
        }
        layer.mask = outline
    }
    required init?(coder: NSCoder) { fatalError() }

    func show(_ g: Genie?, image: UIImage?) {
        guard let g, let cg = image?.cgImage else { stop(); return }
        let fresh = run?.id != g.id
        run = g
        guard fresh else { return }
        began = CACurrentMediaTime()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        // What of the picture the window shows (it may be zoomed in): each strip a row of that.
        let p = g.window.picture, c = g.window.clip.intersection(g.window.picture)
        let u0 = (c.minX - p.minX) / max(1, p.width), uw = c.width / max(1, p.width)
        let v0 = (c.minY - p.minY) / max(1, p.height), vh = c.height / max(1, p.height)
        let n = CGFloat(Self.rows)
        for (i, l) in strips.enumerated() {
            l.contents = cg
            l.contentsRect = CGRect(x: u0, y: v0 + vh * CGFloat(i) / n, width: uw, height: vh / n)
        }
        CATransaction.commit()
        if link == nil {
            let d = CADisplayLink(target: self, selector: #selector(step))
            d.add(to: .main, forMode: .common)
            link = d
        }
        step()
    }

    private func stop() {
        link?.invalidate()
        link = nil
        run = nil
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for l in strips { l.isHidden = true; l.contents = nil }
        CATransaction.commit()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil { stop() }
    }

    private static func ease(_ t: CGFloat) -> CGFloat {
        let x = min(1, max(0, t))
        return x * x * (3 - 2 * x)
    }

    @objc private func step() {
        guard let g = run else { return }
        let length = g.opening ? Genie.opens : Genie.closes
        let time = CGFloat(min(1, (CACurrentMediaTime() - began) / length))
        // How far into the icon: opening runs the same pour backwards.
        let t = g.opening ? 1 - time : time
        let win = convert(g.window.clip.intersection(g.window.picture), from: nil)
        let icon = convert(g.icon.insetBy(dx: g.icon.width * 0.18, dy: g.icon.height * 0.3), from: nil)
        // The rows nearest the icon go first.
        let below = icon.midY >= win.midY
        let lag: CGFloat = 0.85
        let n = Self.rows
        var edges: [(y: CGFloat, x0: CGFloat, x1: CGFloat)] = []
        edges.reserveCapacity(n + 1)
        for i in 0...n {
            let v = CGFloat(i) / CGFloat(n)
            let near = below ? v : 1 - v
            let p = t * (1 + lag) - (1 - near) * lag
            // Sideways first (the funnel forms), then down it.
            let side = Self.ease(p * 1.5)
            let down = Self.ease((p - 0.12) / 0.88)
            let wy = win.minY + v * win.height, iy = icon.minY + v * icon.height
            // (A row past the icon — the window runs lower than the Dock — is drawn up into it
            // as it narrows, so no thread of it is left hanging under the icon.)
            edges.append((wy + (iy - wy) * (below == (wy > iy) ? side : down * down),
                          win.minX + (icon.minX - win.minX) * side,
                          win.maxX + (icon.maxX - win.maxX) * side))
        }
        // Appears out of the icon and is gone into it; opening, it hands over to the window.
        let alpha = Float(Self.ease((1 - t) / 0.12) * (g.opening ? Self.ease((1 - time) / 0.14) : 1))
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (i, l) in strips.enumerated() {
            let a = edges[i], b = edges[i + 1]
            let h = b.y - a.y
            let x0 = min(a.x0, b.x0), x1 = max(a.x1, b.x1)
            l.isHidden = h < 0.05 || x1 - x0 < 0.5
            // (A hair of overlap: no seams between rows at fractional heights.)
            l.frame = CGRect(x: x0, y: a.y, width: max(0, x1 - x0), height: max(0, h) + 0.6)
            l.opacity = alpha
        }
        let path = UIBezierPath()
        path.move(to: CGPoint(x: edges[0].x0, y: edges[0].y))
        for e in edges.dropFirst() { path.addLine(to: CGPoint(x: e.x0, y: e.y)) }
        for e in edges.reversed() { path.addLine(to: CGPoint(x: e.x1, y: e.y)) }
        path.close()
        outline.frame = bounds
        outline.path = path.cgPath
        CATransaction.commit()
        if time >= 1 {
            link?.invalidate()
            link = nil
        }
    }
}

struct GenieFlight: UIViewRepresentable {
    var genie: Genie?
    var image: UIImage?
    func makeUIView(context: Context) -> GenieView { GenieView() }
    func updateUIView(_ v: GenieView, context: Context) { v.show(genie, image: image) }
}

/// Where the Duo's window in hand sits on the screen (the half's viewer, in global points): full
/// screen's flight out lands on it (Nov 8 2026, round 3).
@MainActor
final class InnerWindowSpot {
    static let shared = InnerWindowSpot()
    var frame: CGRect = .zero
    /// The glanced window's place (the inner screen with nothing in hand).
    var glance: CGRect = .zero
}

// MARK: - Full screen: one continuous grow (Nov 8 2026)

// The review: "Full screen in/out is a dissolve between two differently-zoomed copies with a
// cropped state between … A Mac app going full screen is one continuous grow." The windowed view
// and `DuoFullScreen` have a viewer each and used to cross-fade. Now the picture flies: in, from
// the window's frame to the screen (covering it, anchored top-left as a Mac window's content is
// while it zooms); out, from the screen back to the window's frame, whole. The viewers swap
// underneath, each starting where the flight ends, and the status bar stays hidden until the
// window has shrunk.

@MainActor
final class FullScreenZoom: ObservableObject {
    static let shared = FullScreenZoom()
    @Published private(set) var image: UIImage?
    @Published private(set) var place: WindowZoomPlace?
    /// A flight is up (the status bar waits for it; the layouts under it swap meanwhile).
    @Published private(set) var flying = false
    /// The flight has arrived and is fading out: the viewer under it fades in.
    @Published private(set) var landing = false
    private var generation = 0
    static let duration: TimeInterval = 0.42

    /// Where the picture shows the moment before full screen changes (Nov 8 2026, round 3):
    /// `Watcher.setFullScreen` reads it before it publishes, since by the time the flight is asked
    /// for the layouts may already have swapped under it (on the Duo the full-screen viewer was the
    /// one found, so the flight went from the screen to the screen: a hard cut). Good for a moment.
    private(set) var prepared: (place: WindowZoomPlace, image: UIImage?, at: Date)?
    func prepare() {
        guard let screen = (UIApplication.shared.connectedScenes.first as? UIWindowScene)?.screen.bounds,
              let place = WindowZoom.viewerPlace(in: screen) else { prepared = nil; return }
        prepared = (place, WindowZoom.viewerPicture(in: screen), Date())
    }
    /// The prepared start, if it's fresh.
    func takePrepared() -> (place: WindowZoomPlace, image: UIImage?)? {
        defer { prepared = nil }
        guard let p = prepared, Date().timeIntervalSince(p.at) < 0.6 else { return nil }
        return (p.place, p.image)
    }

    /// Into full screen: from where the window's viewer shows its picture to the picture fitted
    /// whole in the screen — exactly where the full-screen viewer opens it (Nov 9 2026: the same
    /// window at its own shape, never covering the screen from a corner).
    func enter(image: UIImage?, from: WindowZoomPlace?, screen: CGRect, corner: CGFloat) {
        guard let image, let from else { return }
        let picture = WindowZoom.fit(image.size, in: screen)
        let s = picture.width / max(1, image.size.width)
        fly(image: image, from: from, to: WindowZoomPlace(clip: screen, picture: picture, corner: corner * s))
    }

    /// Out of full screen: from the screen to the picture fitted whole in the window's frame,
    /// where the windowed viewer opens it (the Mac's reshaped picture lands fitted there after).
    func exit(image: UIImage?, from: WindowZoomPlace?, to frame: CGRect, corner: CGFloat) {
        guard let image, let from, frame.width > 1 else { return }
        let picture = WindowZoom.fit(image.size, in: frame)
        let s = picture.width / max(1, image.size.width)
        fly(image: image, from: from, to: WindowZoomPlace(clip: frame, picture: picture, corner: corner * s))
    }

    /// The window's viewer has laid out (after an exit): the flight lands on it exactly.
    func aim(_ to: WindowZoomPlace) {
        guard flying else { return }
        withAnimation(Motion.settle) { place = to }
    }

    private func fly(image: UIImage, from: WindowZoomPlace, to: WindowZoomPlace) {
        generation &+= 1
        let g = generation
        var t = Transaction(); t.disablesAnimations = true
        withTransaction(t) { self.image = image; self.place = from; self.flying = true; self.landing = false }
        withAnimation(Motion.settle) { self.place = to }
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.duration) { [weak self] in
            guard let self, self.generation == g else { return }
            // The viewer under it shows the same pixels now: a short fade hands over.
            self.landing = true
            withAnimation(Motion.press) { self.place?.opacity = 0 }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.13) { [weak self] in
                guard let self, self.generation == g else { return }
                var t = Transaction(); t.disablesAnimations = true
                withTransaction(t) { self.image = nil; self.place = nil; self.flying = false; self.landing = false }
            }
        }
    }

    func cancel() {
        generation &+= 1
        var t = Transaction(); t.disablesAnimations = true
        withTransaction(t) { image = nil; place = nil; flying = false; landing = false }
    }
}

/// The full-screen flight, drawn over everything at the root (global coordinates).
struct FullScreenZoomFlight: View {
    @ObservedObject var zoom = FullScreenZoom.shared
    var body: some View {
        ZStack(alignment: .topLeading) {
            if let image = zoom.image, let p = zoom.place {
                Image(uiImage: image)
                    .resizable()
                    .interpolation(.high)
                    // At its own shape, never squeezed to the rect (Nov 9 2026).
                    .scaledToFill()
                    .frame(width: p.picture.width, height: p.picture.height, alignment: .topLeading)
                    .clipped()
                    .offset(x: p.picture.minX - p.clip.minX, y: p.picture.minY - p.clip.minY)
                    .frame(width: p.clip.width, height: p.clip.height, alignment: .topLeading)
                    .clipShape(RoundedRectangle(cornerRadius: p.corner, style: .circular))
                    .offset(x: p.clip.minX, y: p.clip.minY)
                    .opacity(p.opacity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Hands its content the flight's state, observed (the window view's fade and header follow it).
struct WithWindowZoom<Content: View>: View {
    @ObservedObject private var zoom = WindowZoom.shared
    @ViewBuilder var content: (WindowZoom) -> Content
    var body: some View { content(zoom) }
}

/// The picture in flight, drawn over the top area (`MainView.phoneBody`). Placed in global
/// space: `origin` is the area's own top-left there.
struct WindowZoomFlight: View {
    @ObservedObject var zoom = WindowZoom.shared
    var origin: CGPoint

    var body: some View {
        ZStack(alignment: .topLeading) {
            if let image = zoom.image, let p = zoom.place {
                let shape = RoundedRectangle(cornerRadius: p.corner, style: .continuous)
                Image(uiImage: image)
                    .resizable()
                    .interpolation(.high)
                    // At its own shape, never squeezed to the rect (Nov 9 2026).
                    .scaledToFill()
                    .frame(width: p.picture.width, height: p.picture.height, alignment: .topLeading)
                    .clipped()
                    .offset(x: p.picture.minX - p.clip.minX, y: p.picture.minY - p.clip.minY)
                    .frame(width: p.clip.width, height: p.clip.height, alignment: .topLeading)
                    .clipShape(shape)
                    .shadow(color: .black.opacity(0.16 * p.opacity), radius: 14, y: 5)
                    .offset(x: p.clip.minX - origin.x, y: p.clip.minY - origin.y)
                    .opacity(p.opacity)
            }
            if zoom.genie != nil {
                GenieFlight(genie: zoom.genie, image: zoom.image)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

// MARK: - One window to the next (Dec 9 2026)

// Sameer: "smooth out some of the ui transitions … the layout changes can be jarring". A switch
// (the edge swipe, the name's menu, a pick) cut from one window's picture to the next's, which
// then slid in 36 pt. Now the window being left is read the moment before the next takes the
// viewer — its picture and where it lay — and the panel slides that out one side as the next
// comes in from the other (`WatchPanel.switched`).

/// The window a switch is leaving, held for the panel to slide out.
@MainActor
final class WindowSwitch {
    static let shared = WindowSwitch()
    /// The side the next window comes from: 1 the right (next), -1 the left (previous). Set by
    /// whoever knows (the swipe, the menu) before the switch; back to 1 once taken.
    var step = 1
    private var left: (image: UIImage?, place: WindowZoomPlace?, at: Date)?

    /// A window in hand is about to give way to another: what shows now, before it changes.
    func leaving() {
        let scene = (UIApplication.shared.connectedScenes.first { $0.activationState == .foregroundActive } ?? UIApplication.shared.connectedScenes.first) as? UIWindowScene
        guard let area = scene?.keyWindow?.bounds, let place = WindowZoom.viewerPlace(in: area), let image = WindowZoom.viewerPicture(in: area) else {
            left = (nil, nil, Date())
            return
        }
        left = (image, place, Date())
    }

    /// The window just left, once (nil when this change wasn't a switch out of a window in hand).
    /// `image` and `place` are nil when it couldn't be read: the next one still slides in.
    func take() -> (image: UIImage?, place: WindowZoomPlace?, step: Int)? {
        defer { left = nil; step = 1 }
        guard let l = left, Date().timeIntervalSince(l.at) < 0.6 else { return nil }
        return (l.image, l.place, step)
    }
}
