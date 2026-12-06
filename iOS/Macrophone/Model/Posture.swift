import MacrophoneKit
import SwiftUI
import UIKit

// The iPhone Duo's pose (Oct 25 2026, Sameer: "a Duo version that supports every fold option of
// the device"). The phone reads the hinge (SwiftUI's `onHingeChange`, iOS 27.1) and the fold's
// region in the scene (`reservedRegions(kind: .division)`), hands them to the shared rule
// (`FoldPose.derive`, MacrophoneKit) and keeps the answer here for every screen. A regular
// iPhone never reads a hinge and stays `.closed` — its layout is untouched.
//
// What's published is only what a layout draws from: the pose, the halves, the rise (in steps —
// `FoldPose.deckRise`). The raw reading isn't: a hinge trembling by half a degree would otherwise
// re-lay the whole main view each time (the third pass).
//
// DEBUG: `MACROPHONE_POSTURE=closed|portrait|landscape|laptop|book[@<angle>]` forces the pose
// (and a fold band in the middle of the scene), so every pose can be laid out and screenshotted
// on a simulator that can't be folded from a script.

@MainActor
final class Posture: ObservableObject {
    static let shared = Posture()

    @Published private(set) var pose: FoldPose = .closed
    /// The two halves of a folded screen (the laptop, the book); nil otherwise.
    @Published private(set) var halves: FoldHalves?
    /// How far the deck has risen as the hinge folds: 0 flat, 1 folded (`FoldPose.deckRise`).
    @Published private(set) var rise: Double = 0
    /// Bumped when the pose changes after the first one is known: a soft tick, a VoiceOver
    /// announcement (the pose the app opens in is no change he made).
    @Published private(set) var settleSeq = 0
    /// The pose so far is a guess: the inner screen measured before the hinge has spoken, so the
    /// no-hinge rule says "open" — upright that drew the flat screen's bar for a frame before the
    /// laptop (Nov 7 2026). The first inner layout waits, hidden, until the hinge speaks or
    /// `hingeWait` has passed.
    @Published private(set) var provisional = false
    /// A regular iPhone held on its side (Dec 5 2026, Sameer: "works well in landscape mode on
    /// standard iPhones"): laid out as the inner screen on its side — the Mac on the left, the
    /// deck on the right — at a phone's sizes (`halves`, `DuoLook`). Never on a Duo or an iPad.
    @Published private(set) var phoneOnSide = false
    /// On its side, which end the camera's island is at: the picture keeps clear of it, the deck
    /// runs out into the empty margin at the other end. Published, so turning the phone straight
    /// from one side to the other (the size never changes) still lays it out again.
    enum Island { case none, leading, trailing }
    @Published private(set) var island: Island = .none
    private var turnWatch: NSObjectProtocol?

    /// Reads which way the screen is turned now; the system settles it a moment after the turn.
    func readIsland() {
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        let now: Island = switch scene?.interfaceOrientation {
        case .landscapeRight: .leading
        case .landscapeLeft: .trailing
        default: .none
        }
        if now != island { island = now }
    }

    private func watchTurns() {
        guard turnWatch == nil, !Device.isPad else { return }
        UIDevice.current.beginGeneratingDeviceOrientationNotifications()
        turnWatch = NotificationCenter.default.addObserver(forName: UIDevice.orientationDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                self?.readIsland()
                try? await Task.sleep(nanoseconds: 500_000_000)
                self?.readIsland()
            }
        }
    }
    /// This phone has a hinge (it has reported one): a Duo, whose cover stays upright. Remembered,
    /// so the next launch knows before the hinge has spoken (a closed Duo held on its side would
    /// otherwise start on its side for a moment).
    private(set) var hasHinge = UserDefaults.standard.bool(forKey: "device.hasHinge")
    static let hingeWait: TimeInterval = 0.3
    /// What the pose was derived from, for the log and the tests (not published: see above).
    private(set) var reading: FoldReading = .none
    /// The pose before this one (what to restore on the way back).
    private(set) var previous: FoldPose = .closed
    var log: DiagnosticLog?

    private var hinge: HingeStatus?
    private var angle: Double = 180
    private var size: CGSize = .zero
    private var screen: CGSize = .zero
    private var division: FoldDivision?
    private var derivedOnce = false
    private var hingeHeard = false
    private var hingeWaitOver = false
    private var hingeWaitTask: Task<Void, Never>?

    #if DEBUG
    /// `MACROPHONE_POSTURE`: the pose, and the angle it's held at.
    struct Forced {
        var pose: FoldPose
        var angle: Double

        init?(_ spec: String?) {
            guard let spec else { return nil }
            let parts = spec.split(separator: "@").map(String.init)
            switch parts.first {
            case "closed": pose = .closed
            case "portrait": pose = .open(landscape: false)
            case "landscape": pose = .open(landscape: true)
            case "laptop": pose = .laptop
            case "book": pose = .book
            default: return nil
            }
            angle = parts.dropFirst().first.flatMap(Double.init) ?? (pose.isFolded ? 112 : pose == .closed ? 0 : 180)
        }
    }
    static let forced = Forced(DebugHooks.env["MACROPHONE_POSTURE"])
    #endif

    /// The hinge, as SwiftUI reports it (nil: no hinge in this hierarchy). The angle only matters
    /// in the rise's steps, so a reading that changes neither the status nor the step is dropped
    /// here, before anything is published.
    func hinge(_ status: HingeStatus?, angle: Double) {
        let stepped = FoldPose.deckRise(angle: angle) != FoldPose.deckRise(angle: self.angle)
        guard status != hinge || stepped else { self.angle = angle; return }
        let wasOpen = hingeOpen
        let hadHinge = hasHinge
        if status != nil, !hasHinge { hasHinge = true; UserDefaults.standard.set(true, forKey: "device.hasHinge") }
        hingeHeard = true
        hinge = status
        self.angle = angle
        recompute()
        if hingeOpen != wasOpen || hasHinge != hadHinge {
            // Opening or closing the phone: UIKit asks the delegate again which ways the app may
            // turn — before the scene has moved, so the answer can't wait on the scene's size.
            for scene in UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }) {
                for window in scene.windows { window.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations() }
            }
        }
    }

    /// The phone is open (flat or partly folded): the app is on, or on its way to, the inner screen.
    var hingeOpen: Bool { hinge == .partiallyOpen || hinge == .fullyOpen }

    /// The scene's size and the fold's region in it (read with the inactive one included, so an
    /// open screen still knows where its fold lies).
    func scene(size: CGSize, division: FoldDivision?) {
        guard size != self.size || division != self.division else { return }
        self.size = size
        self.division = division
        watchTurns()
        readIsland()
        recompute()
    }

    /// The whole screen the scene is on (the system's bars included): which screen it is.
    func screen(size: CGSize) {
        guard size != screen else { return }
        screen = size
        recompute()
    }

    private func recompute() {
        var r = FoldReading(hinge: hinge, angle: angle, size: size, division: division, screen: screen)
        #if DEBUG
        if let f = Self.forced {
            r.hinge = f.pose == .closed ? .closed : f.pose.isFolded ? .partiallyOpen : .fullyOpen
            r.angle = f.angle
            // The inner screen is drawn to scale on the cover: the scene's size is the one to go by.
            r.screen = .zero
            // A band stands for the fold, at the *screen's* middle (the frame's bars are stood
            // in for, so the scene starts under them): across it when the frame is upright
            // (the laptop, flat portrait), down it on its side (the book, flat landscape) —
            // active while folded, there but inactive when flat, as the real region is.
            if size != .zero, f.pose.isInner {
                let w = FoldHalves.defaultFold
                let insets = DebugHooks.frameInsets ?? EdgeInsets()
                let screen = DebugHooks.frame ?? size
                // The bar above the scene is whatever the frame leaves now (the laptop in hand
                // gives the status bar's room back): read off the scene's own height, so the
                // fold stays at the screen's middle either way.
                let top = max(0, screen.height - size.height - insets.bottom)
                let frame = f.pose.foldAcross ? CGRect(x: 0, y: screen.height / 2 - top - w / 2, width: size.width, height: w)
                                              : CGRect(x: screen.width / 2 - insets.leading - w / 2, y: 0, width: w, height: size.height)
                r.division = FoldDivision(frame: frame, isActive: f.pose.isFolded)
            } else if size != .zero {
                r.division = nil
            }
        }
        #endif
        var p = FoldPose.derive(r)
        // A regular iPhone on its side: the side layout, at a phone's sizes.
        let side = !Device.isPad && !hasHinge && r.hinge == nil && p == .closed && r.size.width > r.size.height
        if side { p = .open(landscape: true) }
        if side != phoneOnSide { phoneOnSide = side }
        reading = r
        updateProvisional(p, reading: r)
        let rise = p.isFolded ? FoldPose.deckRise(angle: r.angle) : 0
        if rise != self.rise { self.rise = rise }
        let h = FoldHalves.split(r.size, pose: p, division: r.division)
        if h != halves { halves = h }
        guard p != pose else { return }
        previous = pose
        pose = p
        if derivedOnce { settleSeq &+= 1 }
        log?.add("pose: \(p.name) (\(Int(r.angle))°, \(Int(r.size.width))×\(Int(r.size.height)) on \(Int(r.screen.width))×\(Int(r.screen.height)))")
        // The first pose derived after the first measure is the one the app opened in.
        if size != .zero { derivedOnce = true }
    }

    private func updateProvisional(_ p: FoldPose, reading r: FoldReading) {
        var guess = false
        if #available(iOS 27.1, *) {
            guess = !Device.isPad && !phoneOnSide && p.isInner && r.hinge == nil && !hingeHeard && !hingeWaitOver
        }
        // (The wait runs from the first measure: before it the scene has no size to wait on.)
        if guess, r.size != .zero, hingeWaitTask == nil {
            hingeWaitTask = Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: UInt64(Self.hingeWait * 1e9))
                guard let self else { return }
                hingeWaitOver = true
                if provisional { provisional = false }
            }
        }
        if guess != provisional { provisional = guess }
    }

    /// The fold's line in the scene even when the screen is flat (the inactive region): what an
    /// open layout keeps its controls clear of. Nil on a phone with no fold.
    var foldLine: CGRect? {
        guard let d = reading.division, pose.isInner else { return nil }
        return d.frame
    }

    /// The two halves either side of the fold for a layout laid out as the laptop or the book,
    /// folded or flat (Nov 1 2026: the open screen upright is the laptop laid flat): the
    /// layout's own size split at the fold's region (active or not), else at its middle. The
    /// layout's size, not the scene's: on the phone they are one and the same, but in the
    /// simulator's frame a NavigationStack draws its own vertical bar inside the scene, and a
    /// page measured from the scene ran under it.
    func halves(for pose: FoldPose, in size: CGSize) -> FoldHalves {
        // An iPad has no fold (Nov 18 2026): the Mac gets most of the screen and the deck a
        // phone's width beside it, or a phone's deck's height under it.
        if Device.isPad, reading.division == nil, size.width > 0, size.height > 0 {
            let band: CGFloat = 16
            if pose == .laptop {
                let deck = min(460, max(380, size.height * 0.36)).rounded()
                return FoldHalves(mac: CGRect(x: 0, y: 0, width: size.width, height: size.height - deck - band),
                                  deck: CGRect(x: 0, y: size.height - deck, width: size.width, height: deck))
            }
            let deck = min(460, max(380, size.width * 0.37)).rounded()
            return FoldHalves(mac: CGRect(x: 0, y: 0, width: size.width - deck - band, height: size.height),
                              deck: CGRect(x: size.width - deck, y: 0, width: deck, height: size.height))
        }
        // A regular iPhone on its side: the deck a narrow column on the right, the Mac the rest.
        if phoneOnSide, size.width > 0, size.height > 0 {
            let band: CGFloat = 10
            let deck = min(348, max(330, size.width * 0.43)).rounded()
            return FoldHalves(mac: CGRect(x: 0, y: 0, width: size.width - deck - band, height: size.height),
                              deck: CGRect(x: size.width - deck, y: 0, width: deck, height: size.height))
        }
        return FoldHalves.split(size, pose: pose, division: reading.division)
            ?? FoldHalves(mac: CGRect(origin: .zero, size: size), deck: .zero)
    }
}

/// Reads the hinge and the fold's region into `Posture` — iOS 27.1 only; older systems and
/// regular iPhones pass through untouched. The scene is measured with the keyboard ignored (a
/// folded layout never shrinks for it) in a layer of its own, so the content keeps the keyboard
/// avoidance it always had on the phone: the window view moves up over the keyboard page there.
struct PostureReader: ViewModifier {
    @ObservedObject var posture: Posture

    func body(content: Content) -> some View {
        content
            .background {
                GeometryReader { geo in
                    Color.clear
                        .onChange(of: FoldSnapshot(geo), initial: true) { _, s in posture.scene(size: s.size, division: s.division) }
                }
                .ignoresSafeArea(.keyboard)
            }
            // The whole screen, bars and all: which screen the scene is on.
            .background {
                GeometryReader { geo in
                    Color.clear.onChange(of: geo.size, initial: true) { _, s in posture.screen(size: s) }
                }
                .ignoresSafeArea()
            }
            .modifier(HingeReader(posture: posture))
    }
}

/// The scene's size and its fold, as one Equatable value (so a change in either re-reads once).
private struct FoldSnapshot: Equatable {
    var size: CGSize
    var division: FoldDivision?

    init(_ geo: GeometryProxy) {
        size = geo.size
        if #available(iOS 27.1, *) {
            // The one that splits the view, active or not; the first is the fold. Its frame is
            // in this proxy's own coordinate space, margins included (UIKit's words for the
            // same region).
            if let r = geo.reservedRegions(kind: .division, options: [.includeInactive]).first {
                division = FoldDivision(frame: r.frame, isActive: r.isActive)
            } else {
                division = nil
            }
        } else {
            division = nil
        }
    }
}

private struct HingeReader: ViewModifier {
    @ObservedObject var posture: Posture

    func body(content: Content) -> some View {
        if #available(iOS 27.1, *) {
            content.onHingeChange { _, new in
                // No hinge: the view left a hierarchy that has one (or never had one).
                guard let h = new.hinge else { posture.hinge(nil, angle: 180); return }
                let status: HingeStatus = h.status == .closed ? .closed : h.status == .partiallyOpen ? .partiallyOpen : .fullyOpen
                // `DeviceHinge.angle` is an `Angle` (UIKit's `UIHinge.angle` is the same in radians).
                posture.hinge(status, angle: h.angle.degrees)
            }
        } else {
            content
        }
    }
}
