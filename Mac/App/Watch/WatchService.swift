import AppKit
import Carbon.HIToolbox
import Foundation
import ImageIO
import MacrophoneKit
import ScreenCaptureKit
import UniformTypeIdentifiers

/// Watching (Oct 14 2026): a connected phone asks to see the window of the place it sends to, and
/// this sends it pictures of that one window — plus the phone's keys (Esc, ↑, ↓, Return) and
/// clicks where it's tapped. Never the whole screen, never another window; it stops when the
/// phone stops looking or goes away.
///
/// The pictures come from a stream of the window (Oct 16 2026, `WindowStream`): the window server
/// hands one over only when the window changed, so a still window costs nothing, and a change
/// shows on the phone in a fraction of a second. How much changed decides how soon the next
/// picture goes (`WatchPacing`): a caret or a spinner every few seconds, new output at once.
/// A loop every 1.5 s only checks the window is still there and on screen.
///
/// To a phone that named "video" in its hello the frames go as HEVC (Oct 17 2026, `VideoPipe`:
/// the window's stream, the pacing, the encoder's mailbox and the wire on their own queue — no
/// frame touches the main actor; a chip that can't keep up turns the watch to pictures), at
/// thirty a second while the window scrolls. Any other phone keeps getting pictures, from here.
/// Swipes go the same way (`ScrollPoster`: the link hands each step straight to it). A phone that
/// asks (Aa) gets the window sized for readable text (`WindowFit`), put back when the watch ends.
///
/// Needs Screen Recording for the pictures (the phone says so and can open the setting here) and
/// Accessibility for the actions (which pasting already needs).
@MainActor
final class WatchService {
    private unowned let app: AppModel

    private final class Watch {
        let peer: UUID
        var target: TargetRef
        var task: Task<Void, Never>?
        /// The window being shown, once found. Kept for the watch's life unless it goes away.
        var windowID: CGWindowID?
        var pid: pid_t = 0
        var bundleID: String?
        var appName = ""
        var focus: CGRect?
        var focusAt = Date.distantPast
        var lastState: WatchState?
        var seq = 0
        /// The stream of the window's pictures, while it's on screen.
        var stream: WindowStream?
        /// Input from the phone reaches the pipe and the stream from the input's own queues (Nov 10
        /// 2026, `WatchTouchPace`), no main actor between.
        let touch = TouchRelay()
        /// The picture's width as the wire stepped it (`WatchWireSizer`); nil = the watch's ceiling.
        var wireWidth: Int?
        /// The newest picture not sent yet, and how much of the window changed since the last one sent.
        var latest: CVPixelBuffer?
        var latestSeq = 0
        var changedSince = 0.0
        /// The biggest single change since the question was last read.
        var changedSinceRead = 0.0
        var lastSentAt = Date.distantPast
        /// Until when the next picture goes at once, whatever changed (an action just happened).
        var forceUntil = Date.distantPast
        var hurriedAt = Date.distantPast
        var sendTask: Task<Void, Never>?
        /// The question the window is asking, as last read (sent with each picture).
        var prompt: WatchPrompt?
        /// When it's asked with real controls (a question card), the controls to press.
        var axPrompt: AXPrompt?
        var promptAt = Date.distantPast
        /// The phone decodes video (its hello named it); else it gets pictures.
        var wantsVideo = false
        /// Milliseconds each picture took to make, for the line the log gets when the watch ends
        /// — numbers only; and when each went, for the peak a second. (Video's are the pipe's.)
        var frameMs: [Int] = []
        var sentAt: [Date] = []
        /// Video, off the main thread: made with the stream, gone with it.
        var pipe: VideoPipe?
        /// The question being read off the latest frame (one read at a time, off the send path).
        var reading: Task<Void, Never>?
        /// Swipes, off the main thread.
        let poster: ScrollPoster
        /// The pointer, typing and held keys (Oct 19 2026), off the main thread.
        let input = InputPoster()
        /// The phone's trackpad is in use: the pointer stays where it's left, and each frame's
        /// words say where the Mac's own pointer is (the phone's starts there).
        var pointerShown = false
        /// While the pointer is up, the Mac's pointer shape is read and sent on each change
        /// (Nov 1 2026, `MacCursor`), to a phone that draws it.
        var cursorTask: Task<Void, Never>?
        /// The window's real corners, read once per picture size and sent to a phone that clips
        /// with them (Nov 9 2026, `WindowMaskCapture`): the size last asked for, the mask last
        /// sent, and the read under way.
        var maskFor: CGSize?
        var maskSent: WatchWindowMask?
        var maskTask: Task<Void, Never>?
        /// With companions: what the stream shows (the display's filter and the area in it), so
        /// the mask is read off the same picture.
        var maskFilter: SCContentFilter?
        var maskSource: CGRect?
        /// A window was found and shown at least once: only then can it be "closed".
        var sawWindow = false
        /// When the window it showed was first found gone: a beat later, still gone, it's closed.
        var goneAt: Date?
        /// The phone asked to close the window: gone right after that needs no beat.
        var closeAskedAt = Date.distantPast
        /// Live shapes while the finger drags the window's corner (Nov 9 2026): the newest one
        /// waiting for the throttle's next slot, when the last was applied, and the drag's
        /// counts for the one log line at its end.
        var liveShapePending: CGFloat?
        var liveShapeTask: Task<Void, Never>?
        var liveShapeAppliedAt = Date.distantPast
        var liveShapes = 0
        var liveShapesSince: Date?
        var liveShapeFirstWidth: CGFloat?
        var liveShapeStats: VideoPipe.Stats?
        /// When typing was last logged (a line per sentence, not per keystroke).
        var typedLogAt = Date.distantPast
        /// The whole screen: the app in front, as last told.
        var lastFront: FrontApp?
        /// The whole screen: the display its stream shows (Pick a display, Oct 19 2026).
        var desktopDisplay: CGDirectDisplayID?
        var desktopSize: CGSize?
        /// When the window was last seen in front: a swipe's steps skip the check for a moment
        /// (each one listed every window on the Mac, thirty times a second, on the thread that
        /// sends the pictures).
        var inFrontAt = Date.distantPast
        /// The window sized for readable text (Aa), to put back when the watch ends — and the
        /// size the phone asked for, applied once the window is found.
        var fit: WindowFit.Record?
        var wantedFit: WatchFit = .normal
        /// The phone's view's shape, asked before the window was found (it comes with the watch):
        /// taken before the first picture.
        var wantedShape: CGFloat?
        /// The window's frame before the first Window menu size (Back to How It Was).
        var beforeWindowChanges: CGRect?
        /// When the phone's view's shape was last put on the window (Dec 9 2026): the loop looks
        /// again every tenth of a second for a moment. An app takes its new frame a beat after
        /// it's asked; a look that came before that kept the stream at the old size, and the next
        /// was a second and a half away — his phone's log: "takes the view's shape", then the
        /// picture at that shape 2.2 s later (0.4 s when the look happened to come after).
        var reshapedAt = Date.distantPast
        /// The windows that belong with it right now (Oct 19 2026, `WatchCompanions`: a service's
        /// Open panel over it, a menu, a sheet), streamed with it over `area` — the part of the
        /// screen the picture shows (nil = the window alone, the phone's fractions are the window's).
        var settle = WatchCompanions.Settle()
        var companions: [WatchCompanions.Window] = []
        var area: CGRect?
        /// The window's frame at the last look (the place to type is given as a fraction of it).
        var windowBounds: CGRect?
        /// When the phone last clicked or typed: companions are looked for more often for a moment
        /// (a menu opens a beat after the click that opened it).
        var inputAt = Date.distantPast
        /// The wait between looks, so an action can cut it short.
        private var waiting: CheckedContinuation<Void, Never>?
        private var waitTimer: Task<Void, Never>?
        /// The wait before the next picture is due (pacing), cut short by an action.
        private var pacing: Task<Void, Never>?
        init(peer: UUID, target: TargetRef, timing: Bool) { self.peer = peer; self.target = target; poster = ScrollPoster(timing: timing) }

        /// Sleeps `seconds`, or until `wake()` — one timer, no polling in between.
        @MainActor func wait(_ seconds: Double) async {
            await withCheckedContinuation { c in
                waiting = c
                waitTimer = Task { @MainActor [weak self] in
                    try? await Task.sleep(nanoseconds: UInt64(seconds * 1e9))
                    self?.wake()
                }
            }
        }

        /// Look again right away (an action just happened).
        @MainActor func wake() {
            waitTimer?.cancel()
            waitTimer = nil
            let c = waiting
            waiting = nil
            c?.resume()
        }

        @MainActor func pause(_ seconds: Double) async {
            let t: Task<Void, Never> = Task { _ = try? await Task.sleep(nanoseconds: UInt64(max(0, seconds) * 1e9)) }
            pacing = t
            await t.value
            pacing = nil
        }

        /// The next picture goes now, whatever changed (an action just happened).
        @MainActor func hurry() {
            forceUntil = Date().addingTimeInterval(2)
            hurriedAt = Date()
            pacing?.cancel()
            pacing = nil
            pipe?.hurry()
            stream?.touched()
        }

        @MainActor func dropStream() {
            touch.set(pipe: nil, stream: nil)
            pipe?.stop()
            pipe = nil
            alone()
            guard let s = stream else { return }
            stream = nil
            latest = nil
            Task { await s.stop() }
        }

        /// The picture is the window alone (again): the phone's fractions are the window's.
        @MainActor func alone() {
            settle.reset()
            companions = []
            area = nil
            maskFilter = nil
            maskSource = nil
            poster.area = nil
            input.set(area: nil)
        }

        /// Puts a window sized for the phone back to its own size and place.
        @MainActor func restoreFit() {
            guard let r = fit else { return }
            fit = nil
            WindowFit.restore(r)
        }
    }

    private var watches: [UUID: Watch] = [:]
    /// The swipe posters by phone, for the link's receive loop (no main actor between): guarded
    /// by the lock, not the actor.
    private nonisolated let postersLock = NSLock()
    private nonisolated(unsafe) var posters: [UUID: ScrollPoster] = [:]
    private nonisolated(unsafe) var inputs: [UUID: InputPoster] = [:]
    private var content: SCShareableContent?
    private var contentAt = Date.distantPast
    private var askedForPermission = false
    /// The widest picture sent, in pixels — narrower over a remote link (away from home), where
    /// every picture crosses a slower path.
    static let maxWidth: CGFloat = 1500
    static let remoteMaxWidth: CGFloat = 1000
    /// Video at the window's own Retina sharpness (Oct 18 2026, "high fidelity"): text holds up
    /// when you zoom in; HEVC carries it easily at home, a little less away.
    static let videoMaxWidth: CGFloat = 2560
    /// (2000 since Nov 10 2026: the Duo's inner screen is 1,935 px across a window's half, and
    /// 1600 read soft there; the wire sizer steps it down when the link can't carry it.)
    static let remoteVideoMaxWidth: CGFloat = 2000
    private func maxWidth(for w: Watch) -> CGFloat {
        let ceiling = ceilingWidth(for: w)
        guard w.wantsVideo, let stepped = w.wireWidth else { return ceiling }
        return min(ceiling, CGFloat(stepped))
    }

    /// The widest picture this watch sends, before the wire steps it down.
    private func ceilingWidth(for w: Watch) -> CGFloat {
        if w.wantsVideo { return app.isRemote(w.peer) ? Self.remoteVideoMaxWidth : Self.videoMaxWidth }
        return app.isRemote(w.peer) ? Self.remoteMaxWidth : Self.maxWidth
    }

    /// Who's watching what, for the menu ("Your iPhone is watching Claude").
    private(set) var watching: [UUID: String] = [:]
    var onChange: () -> Void = {}

    init(app: AppModel) { self.app = app }

    #if DEBUG
    /// MACROPHONE_WATCH_TIMING=1: one line per picture with what each stage cost (numbers only).
    private let timing = ProcessInfo.processInfo.environment["MACROPHONE_WATCH_TIMING"] == "1"
    #else
    private let timing = false
    #endif
    private static func ms(_ t: DispatchTime) -> Int { Int((DispatchTime.now().uptimeNanoseconds - t.uptimeNanoseconds) / 1_000_000) }

    static let screenRecordingSettingsURL = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!

    // MARK: Start / stop

    func set(_ target: TargetRef?, for peer: UUID) {
        guard let target else { stop(peer); return }
        // The screen fitted to this phone stays while it shows the Whole Screen (`VirtualScreen`).
        VirtualScreen.shared.watchChanged(peer, desktop: DesktopWatch.isDesktop(target))
        // The same window, watched again within the grace (the phone back from the background, a
        // link that blipped — Nov 8 2026, round 3): its sizes carry over, so Done still puts it back.
        var carried: Parked?
        if let p = parked.removeValue(forKey: peer) {
            p.task?.cancel()
            if p.target == target { carried = p } else { putBack(p) }
        }
        if let w = watches[peer] {
            if w.target != target {
                w.restoreFit()
                w.wantedFit = .normal
                w.wantedShape = nil
                w.target = target
                w.windowID = nil
                w.dropStream()
                w.focus = nil
                w.focusAt = .distantPast
            }
            w.wake()
            return
        }
        let w = Watch(peer: peer, target: target, timing: timing)
        if let carried {
            w.fit = carried.fit
            w.beforeWindowChanges = carried.before
            app.log.add("watching: the same window again within \(Int(Self.restoreGrace)) s — its size carries over")
        }
        // Video to a phone that decodes it (Oct 17 2026) — a busy chip turns a watch to pictures
        // by itself. `defaults write com.sameer.macrophone.mac watch.video -bool NO` keeps pictures.
        w.wantsVideo = app.server.phones(with: WatchVideo.feature).contains(peer) && (AppPaths.defaults.object(forKey: "watch.video") as? Bool ?? true)
        // A swipe's start: the window is brought forward only when another covers the spot; the
        // steps don't wait for that.
        w.poster.onBegan = { [weak self, weak w] spot in
            Task { @MainActor in
                guard let self, let w, let wid = w.windowID, WindowServer.spot(spot, watched: wid, pid: w.pid) == .covered else { return }
                self.act(on: w.peer, what: "scroll", quiet: true) { _ in }
            }
        }
        // The pointer, typing and held keys: posted from the input's own queue. A click on a window
        // that isn't on top (or the whole screen) first asks here to bring what's there forward.
        w.input.onRaise = { [weak w] spot, done in
            Task { @MainActor in
                defer { done() }
                guard let w, let wid = w.windowID else { return }
                if wid == WindowServer.desktopID { await Self.raiseWindow(at: spot); return }
                guard let running = NSRunningApplication(processIdentifier: w.pid), !running.isTerminated else { return }
                _ = try? await Paster.bringToFront(running, windowID: wid, required: true, name: w.appName)
                w.inFrontAt = Date()
            }
        }
        let touch = w.touch
        w.input.onInput = { [weak self, weak w] what in
            touch.now()
            Task { @MainActor in
                guard let self, let w else { return }
                w.hurry()
                w.inputAt = Date()
                if what == "key-return", let wid = w.windowID, wid != WindowServer.desktopID { self.app.replies.engaged(windowID: wid, bundleID: w.bundleID) }
                if what == "type" {
                    // A line per burst of typing, not per keystroke (never the words).
                    guard Date().timeIntervalSince(w.typedLogAt) > 10 else { return }
                    w.typedLogAt = Date()
                }
                self.app.log.add("watch \(what)\(w.windowID == WindowServer.desktopID ? " (whole screen)" : "")")
                w.wake()
            }
        }
        w.input.onMotion = { touch.now() }
        w.input.onPointerShown = { [weak self, weak w] shown in
            Task { @MainActor in
                guard let self, let w else { return }
                w.pointerShown = shown
                self.followCursor(w, shown)
                // The phone draws the one pointer (instant; the Mac's own in the stream lagged it
                // as a ghost). It starts where the Mac's pointer is: the words say so at once.
                self.tellPipe(w)
                w.pipe?.sendWords()
                w.hurry()
                self.app.log.add("watch pointer \(shown ? "shown" : "hidden")")
            }
        }
        postersLock.lock(); posters[peer] = w.poster; inputs[peer] = w.input; postersLock.unlock()
        watches[peer] = w
        app.log.add("watching started (\(AppModel.kind(SendSelection(target: target))), \(w.wantsVideo ? "video" : "pictures"))")
        w.task = Task { [weak self] in await self?.run(w) }
    }

    func stop(_ peer: UUID) {
        VirtualScreen.shared.watchChanged(peer, desktop: false)
        guard let w = watches.removeValue(forKey: peer) else { return }
        w.task?.cancel()
        w.sendTask?.cancel()
        w.reading?.cancel()
        postersLock.lock(); posters[peer] = nil; inputs[peer] = nil; postersLock.unlock()
        w.poster.stop()
        w.input.stop()
        w.cursorTask?.cancel()
        w.maskTask?.cancel()
        w.liveShapeTask?.cancel()
        if w.input.clicks + w.input.moves + w.input.typed > 0 {
            app.log.add("watch input: \(w.input.clicks) clicks, \(w.input.moves) pointer moves (\(w.input.missed) didn't land, warped there), \(w.input.typed) characters typed")
        }
        let v = w.pipe?.snapshot() ?? VideoPipe.Stats()
        let ms = (w.frameMs + v.frameMs).sorted()
        if !ms.isEmpty {
            func median(_ a: [Int]) -> Int { let s = a.sorted(); return s.isEmpty ? 0 : s[s.count / 2] }
            app.log.add("watching: \(ms.count) frames (\(v.videoFrames) video) · median \(ms[ms.count / 2]) ms · slowest tenth \(ms[ms.count * 9 / 10]) ms to make · peak \(Self.peakPerSecond(w.sentAt + v.sentAt)) a second · \(w.poster.steps) scroll steps in \(w.poster.gestures) swipes · window gave \(v.given) (\(v.givenChanged) changed), held \(v.heldForPace) for pace, \(v.heldForWire) for the wire, sending median \(median(v.sendMs)) ms")
        }
        park(w)
        w.dropStream()
        w.wake()
        watching[peer] = nil
        onChange()
        app.log.add("watching stopped")
    }

    /// Quitting: every window back now.
    func stopAll() {
        watches.keys.forEach(stop)
        for p in parked.values { p.task?.cancel(); putBack(p) }
        parked = [:]
        VirtualScreen.shared.quit()
    }

    // MARK: The window's size through a pause (Nov 8 2026, round 3)

    // Every stop put the window back at once — the phone's Done, but also its pause when the app
    // left the screen and a link that blipped, each a `watch(nil)` or a disconnect. A pocket-and-
    // return or a Wi-Fi blip moved the Mac's window twice and the phone came back to a window at
    // the Mac's own shape. Now a stop parks the sizes for a grace: the same window watched again
    // carries them over (Done after that still puts it back — `beforeWindowChanges` lives on);
    // another window, the grace running out, or quitting puts it back.

    /// A stopped watch's sizes, kept for `restoreGrace`.
    struct Parked {
        let target: TargetRef
        let pid: pid_t
        let windowID: CGWindowID?
        let fit: WindowFit.Record?
        let before: CGRect?
        var task: Task<Void, Never>?
    }
    private var parked: [UUID: Parked] = [:]
    static let restoreGrace: TimeInterval = 45

    private func park(_ w: Watch) {
        guard w.fit != nil || w.beforeWindowChanges != nil else { return }
        var p = Parked(target: w.target, pid: w.pid, windowID: w.windowID, fit: w.fit, before: w.beforeWindowChanges, task: nil)
        w.fit = nil
        w.beforeWindowChanges = nil
        let peer = w.peer
        p.task = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(Self.restoreGrace * 1e9))
            guard !Task.isCancelled, let self, let kept = self.parked.removeValue(forKey: peer) else { return }
            self.putBack(kept)
            self.app.log.add("watching: the window goes back to its own size (\(Int(Self.restoreGrace)) s after the watch stopped)")
        }
        parked[peer] = p
        app.log.add("watch fit: the window keeps its size for \(Int(Self.restoreGrace)) s")
    }

    /// Puts a parked window back: the Aa size first, then the frame from before the view shaped it.
    private func putBack(_ p: Parked) {
        if let r = p.fit { WindowFit.restore(r) }
        guard let f = p.before, let wid = p.windowID, wid != WindowServer.desktopID, Paster.isTrusted,
              let win = AX.window(in: AX.app(p.pid), id: wid), AX.isAlive(win), !AX.bool(win, "AXFullScreen") else { return }
        _ = WindowFit.set(win, frame: f)
    }

    /// This phone is shown the Whole Screen right now.
    func isWatchingDesktop(_ peer: UUID) -> Bool { watches[peer].map { DesktopWatch.isDesktop($0.target) } ?? false }

    /// The Whole Screen moved to another display or changed size: every watch of it looks now.
    func desktopChanged() {
        for w in watches.values where DesktopWatch.isDesktop(w.target) { w.hurry(); w.wake() }
    }

    /// The windows phones are looking at now.
    var watchedWindows: Set<CGWindowID> { Set(watches.values.compactMap(\.windowID)) }

    // MARK: The loop — is the window there?

    private func run(_ w: Watch) async {
        while !Task.isCancelled, watches[w.peer] === w {
            let state = await look(w)
            // The whole screen: the app in front goes with the frames (and on its own when it changed).
            if w.windowID == WindowServer.desktopID {
                let front = Self.frontApp()
                if front != w.lastFront { w.lastFront = front; tellPipe(w); w.pipe?.sendWords() }
            }
            if state != w.lastState {
                w.lastState = state
                if case .live(let name) = state { watching[w.peer] = name } else { watching[w.peer] = nil }
                onChange()
                await app.server.send(.watchState(state), to: w.peer)
            }
            // Companions are looked for every quarter second for a moment after a click or a key (a
            // menu opens a beat after its click), every half second while there are some.
            let soon = Date().timeIntervalSince(w.reshapedAt) < 1.5 ? 0.1 : Date().timeIntervalSince(w.inputAt) < 2.5 ? 0.25 : w.area != nil ? 0.5 : 1.5
            if !Task.isCancelled { await w.wait(soon) }
        }
    }

    /// One check: the window is there and on screen, the stream is running, and where the place
    /// to type is. Returns how watching is going.
    private func look(_ w: Watch) async -> WatchState {
        // Locked: the window can't be shown or used until he unlocks it.
        if StayAwake.isLocked {
            w.dropStream()
            return .unavailable("Your Mac is locked — unlock it to see and use its windows", canReveal: false)
        }
        // Where to look.
        if let reason = await resolve(w) { w.dropStream(); return reason }
        guard let wid = w.windowID, var place = WindowServer.info(wid) else {
            w.windowID = nil
            w.dropStream()
            return .unavailable("\(w.appName)'s window isn't open", canReveal: false)
        }

        // Permission: ask once per launch, then only look. Touching ScreenCaptureKit while it's off
        // raises the system prompt again — every look, when the grant is stale.
        if !CGPreflightScreenCaptureAccess() {
            if !askedForPermission {
                askedForPermission = true
                app.log.add("watching: Screen Recording is off — asked once")
                CGRequestScreenCaptureAccess()
            }
            w.dropStream()
            return .needsPermission
        }
        w.sawWindow = true
        guard place.onScreen else {
            return .unavailable("\(w.appName)'s window is minimized or on another desktop", canReveal: true)
        }
        // The size the phone asked for before the window was found (Aa). Before the first
        // picture: the window takes its new size first, so the phone never sees the old shape and
        // then re-fits to the new one (Oct 19 2026, Sameer: "it seems to show the full window and
        // then crop down to the zoomed view … every time I go over").
        if w.wantedFit != .normal, w.fit == nil {
            applyFit(w)
            if let target = w.fit?.applied {
                for _ in 0..<12 {
                    if let now = WindowServer.info(wid), abs(now.bounds.width - target.width) < 2, abs(now.bounds.height - target.height) < 2 {
                        place = now
                        break
                    }
                    try? await Task.sleep(nanoseconds: 25_000_000)
                }
                if let now = WindowServer.info(wid) { place = now }
            }
        }

        // The phone's view's shape, asked with the watch (Nov 4 2026): the window takes it before
        // the first picture, as Aa's sizes do just above — the phone sees it open at its shape, not
        // at its own and then jump.
        if let aspect = w.wantedShape, wid != WindowServer.desktopID {
            w.wantedShape = nil
            if let target = reshape(w, aspect: aspect) {
                w.reshapedAt = Date()
                for _ in 0..<12 {
                    if let now = WindowServer.info(wid), abs(now.bounds.width - target.width) < 2, abs(now.bounds.height - target.height) < 2 {
                        place = now
                        break
                    }
                    try? await Task.sleep(nanoseconds: 25_000_000)
                }
                if let now = WindowServer.info(wid) { place = now }
            }
        }

        // The whole screen moved to another display (picked on the phone, or this one unplugged).
        // (Or the display fitted to the phone is being made or reshaped: its stream waits for it,
        // and one of another size is made again — Nov 16 2026, `VirtualScreen`.)
        if wid == WindowServer.desktopID {
            for _ in 0..<80 where VirtualScreen.shared.busy { try? await Task.sleep(nanoseconds: 100_000_000) }
            place = (place.onScreen, WindowServer.desktopBounds)
        }
        if wid == WindowServer.desktopID, w.stream != nil, w.desktopDisplay != MacDisplays.watched || w.desktopSize != place.bounds.size { w.dropStream() }
        if let s = w.stream {
            await s.resize(to: place.bounds.size, maxWidth: maxWidth(for: w))
        } else {
            let made: WindowStream?
            if wid == WindowServer.desktopID {
                made = await desktopStream(w)
            } else if let scw = await scWindow(wid) {
                made = WindowStream(window: scw, frame: place.bounds.size, maxWidth: maxWidth(for: w), maxRate: rate(w), video: w.wantsVideo)
            } else {
                made = nil
            }
            guard let s = made else {
                w.windowID = nil
                return .unavailable("\(w.appName)'s window isn't open", canReveal: false)
            }
            if w.wantsVideo {
                let pipe = VideoPipe(peer: w.peer, server: app.server, rate: rate(w), timing: timing,
                                     size: s.size, ceiling: Int(ceilingWidth(for: w)), width: w.wireWidth, followsWire: app.isRemote(w.peer))
                pipe.onWireStep = { [weak self, weak w, weak s] step in
                    Task { @MainActor in
                        guard let self, let w, let s, w.stream === s else { return }
                        w.wireWidth = step.width
                        self.app.log.add("watch: picture stepped \(step.down ? "down" : "up") to \(step.width) px (sends \(step.sendMs) ms\(step.held > 0 ? ", \(step.held) frames held for the wire" : ""))")
                        await s.setMaxWidth(self.maxWidth(for: w))
                    }
                }
                pipe.onFallback = { [weak self, weak w] why in
                    Task { @MainActor in
                        guard let self, let w else { return }
                        self.app.log.add("watching: \(why) — pictures instead")
                        self.pictures(w)
                    }
                }
                pipe.onSettled = { [weak self, weak w] pixels in
                    Task { @MainActor in
                        guard let self, let w, w.reading == nil else { return }
                        w.reading = Task { [weak self, weak w] in
                            defer { w?.reading = nil }
                            guard let self, let w, let image = await Task.detached(priority: .utility, operation: { WindowStream.image(pixels) }).value else { return }
                            let changed = await self.readPrompt(w, image)
                            w.pipe?.readDone()
                            if changed { self.tellPipe(w); w.pipe?.sendWords() }
                        }
                    }
                }
                w.pipe = pipe
                pipe.set(words(w))
                w.poster.onInput = { [touch = w.touch] in touch.now() }
            }
            s.onFrame = { [weak self, weak w, weak s] pixels, changed in
                // Video: straight to the pipe, off the main thread. Pictures: the main actor's loop.
                if let pipe = w?.pipe { pipe.arrived(pixels, changed: changed); return }
                Task { @MainActor in
                    guard let self, let w, let s, w.stream === s else { return }
                    self.arrived(pixels, changed: changed, w)
                }
            }
            s.onStop = { [weak self, weak w, weak s] error in
                let code = (error as NSError?)?.code ?? 0
                Task { @MainActor in
                    guard let self, let w, w.stream === s else { return }
                    // macOS stopped the stream (a window moved displays, a display changed): start
                    // a fresh one on the next look instead of leaving the picture frozen.
                    self.app.log.add("watching: the stream stopped (code \(code)) — starting it again")
                    w.dropStream()
                    self.content = nil
                    w.wake()
                }
            }
            do { try await s.start() } catch {
                if !CGPreflightScreenCaptureAccess() { return .needsPermission }
                content = nil
                app.log.add("watching: the window's stream didn't start")
                return .unavailable("Couldn't see \(w.appName)'s window", canReveal: true)
            }
            w.stream = s
            w.touch.set(pipe: w.pipe, stream: s)
            w.forceUntil = Date().addingTimeInterval(5)
            // Which display, and its scale (numbers only): a window on an external display is the
            // case to tell apart.
            let displays = MacDisplays.online()
            let on = displays.firstIndex { CGDisplayBounds($0).contains(CGPoint(x: place.bounds.midX, y: place.bounds.midY)) }
            let scaleOn = NSScreen.screens.first { ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID) == on.map({ displays[$0] }) }?.backingScaleFactor ?? 0
            app.log.add("watching: streaming the window (display \((on ?? -1) + 1) of \(displays.count), \(Int(scaleOn))×)")
        }

        // What's laid over the window right now (an Open panel, a menu, a sheet) goes in the picture.
        w.windowBounds = place.bounds
        if wid != WindowServer.desktopID, let s = w.stream { await followCompanions(w, wid, place.bounds, s) }

        // Where the place to type is (every few seconds; off the main thread — it walks the window).
        if Date().timeIntervalSince(w.focusAt) > 5 {
            w.focusAt = Date()
            let pid = w.pid, bid = w.bundleID
            w.focus = await Task.detached(priority: .utility) { Self.focusRect(pid: pid, windowID: wid, bundleID: bid) }.value ?? w.focus
            tellPipe(w)
        }
        if w.poster.window != wid { w.poster.window = wid; w.input.set(window: wid, pid: w.pid) }
        // The picture's size changed (the stream started, the window was resized, companions came
        // or went): the phone gets the window's corners at that size (Nov 9 2026).
        if let s = w.stream, wid != WindowServer.desktopID {
            let px = CGSize(width: s.size.width, height: s.size.height)
            if px != w.maskFor { w.maskFor = px; refreshMask(w, wid: wid, pixels: px) }
        }
        return .live(appName: w.appName)
    }

    // MARK: The window's corners (Nov 9 2026)

    /// Reads the window's corners off one frame with alpha and sends them to the phone — a beat
    /// after the size settles (a resize passes through sizes), never the same mask twice. With
    /// companions the picture is a piece of the display (square); the whole screen never asks.
    private func refreshMask(_ w: Watch, wid: CGWindowID, pixels: CGSize) {
        w.maskTask?.cancel()
        guard app.server.phones(with: WatchWindowMask.feature).contains(w.peer) else { return }
        let size = (width: Int(pixels.width), height: Int(pixels.height))
        w.maskTask = Task { @MainActor [weak self, weak w] in
            try? await Task.sleep(nanoseconds: 150_000_000)
            guard let self, let w, !Task.isCancelled, let s = w.stream, s.size.width == size.width, s.size.height == size.height else { return }
            // Off the very picture the stream shows: the window alone, or — with companions (a
            // sheet, a panel, an app's own child window inside it) — the display's area with them.
            let read: (mask: WatchWindowMask?, ms: Int, how: String)
            if let filter = w.maskFilter, let source = w.maskSource {
                read = await WindowMaskCapture.read(filter: filter, source: source, windowID: nil, size: size)
            } else {
                guard let scw = await self.scWindow(wid), !Task.isCancelled else { return }
                read = await WindowMaskCapture.read(filter: SCContentFilter(desktopIndependentWindow: scw), source: nil, windowID: wid, size: size)
            }
            guard !Task.isCancelled, w.stream === s else { return }
            let with = w.companions.isEmpty ? "" : ", with \(w.companions.count) companions"
            if let m = read.mask {
                self.app.log.add("window mask: \(Int(m.radius)) px round at \(m.width)×\(m.height), read in \(read.ms) ms (\(read.how)\(m.corners == nil ? ", radius only" : ", \(m.corners!.count) bytes")\(with))")
            } else {
                self.app.log.add("window mask: nothing to read at \(size.width)×\(size.height) (\(read.how), \(read.ms) ms\(with)) — the phone keeps its own guess")
            }
            guard let mask = read.mask, mask != w.maskSent else { return }
            w.maskSent = mask
            await self.app.server.sendMask(mask, to: w.peer)
        }
    }

    /// The windows laid over the watched one right now (`WatchCompanions`, one window list): when
    /// the set or the area changes the stream shows them with it, over the part of the display
    /// around them, and the phone's clicks and swipes map to that; when they've gone a moment, the
    /// window alone again. Not every look: only on a change (`Settle`).
    private func followCompanions(_ w: Watch, _ wid: CGWindowID, _ bounds: CGRect, _ s: WindowStream) async {
        let front = NSWorkspace.shared.frontmostApplication?.processIdentifier == w.pid
        let found = WatchCompanions.select(watched: wid, in: WindowServer.companionList(), hostInFront: front, me: ProcessInfo.processInfo.processIdentifier)
        let plan = found.isEmpty ? nil : WatchCompanions.Plan(
            ids: found.map(\.id), area: WatchCompanions.area(window: bounds, companions: found.map(\.bounds), display: Self.display(around: bounds)))
        let before = w.companions.count
        switch w.settle.next(plan) {
        case .none:
            return
        case .show(let p):
            // New windows: the shareable content is read again.
            guard let c = try? await refreshContent(), w.stream === s,
                  let host = c.windows.first(where: { $0.windowID == wid }),
                  let display = c.displays.first(where: { $0.frame.contains(CGPoint(x: bounds.midX, y: bounds.midY)) }) ?? c.displays.first(where: { $0.frame.intersects(bounds) }) else {
                w.settle.reset()
                return
            }
            let others = p.ids.compactMap { id in c.windows.first { $0.windowID == id } }
            await s.show(display: display, windows: [host] + others, area: p.area)
            guard w.stream === s else { return }
            w.companions = found
            w.area = p.area
            w.maskFilter = SCContentFilter(display: display, including: [host] + others)
            w.maskSource = p.area.offsetBy(dx: -display.frame.minX, dy: -display.frame.minY)
            w.poster.area = p.area
            w.input.set(area: p.area)
        case .alone:
            guard let scw = await scWindow(wid), w.stream === s else { w.settle.reset(); return }
            await s.show(window: scw)
            guard w.stream === s else { return }
            w.alone()
        }
        if w.companions.count != before {
            // Which (owner and layer only — never a title), so a false companion can be told apart.
            let kinds = w.companions.map { "\($0.owner ?? "?")@\($0.layer)" }.joined(separator: ", ")
            app.log.add("watch: with \(w.companions.count) companion windows\(kinds.isEmpty ? "" : " (\(kinds))")")
        }
        tellPipe(w)
        w.hurry()
    }

    /// The display a window is on (most of it), in global points.
    private static func display(around r: CGRect) -> CGRect? {
        var ids = [CGDirectDisplayID](repeating: 0, count: 16)
        var n: UInt32 = 0
        guard CGGetActiveDisplayList(16, &ids, &n) == .success else { return nil }
        return ids.prefix(Int(n)).map { CGDisplayBounds($0) }.max { a, b in
            let x = a.intersection(r), y = b.intersection(r)
            return (x.isNull ? 0 : x.width * x.height) < (y.isNull ? 0 : y.width * y.height)
        }
    }

    /// The place to type as a fraction of what's streamed (the window, or the wider area with its
    /// companions).
    private func shownFocus(_ w: Watch) -> CGRect? {
        guard let f = w.focus, let area = w.area, let wb = w.windowBounds else { return w.focus }
        return WatchCompanions.reframe(f, window: wb, in: area)
    }

    /// The windows shown with the watched ones (the Every Window list leaves them out).
    var companionWindows: Set<CGWindowID> { Set(watches.values.flatMap { $0.companions.map(\.id) }) }

    /// What each video frame carries, as of now.
    private func words(_ w: Watch) -> VideoPipe.Words {
        .init(appName: w.appName, bundleID: w.bundleID, focus: shownFocus(w), prompt: w.prompt,
              front: w.windowID == WindowServer.desktopID ? Self.frontApp() : nil,
              points: w.stream?.windowSize, cursor: cursorInWindow(w))
    }

    /// Where the Mac's own pointer is, as a fraction of the watched window — while the phone's
    /// trackpad is up and the pointer is inside the window (nil otherwise): the phone's pointer
    /// starts there instead of at the window's centre.
    private func cursorInWindow(_ w: Watch) -> CGPoint? {
        // With companions the picture is the wider area, and the phone's fractions are of that.
        guard w.pointerShown, let wid = w.windowID, let b = w.area ?? WindowServer.bounds(of: wid), b.width > 0, b.height > 0,
              let c = CGEvent(source: nil)?.location, b.contains(c) else { return nil }
        return CGPoint(x: (c.x - b.minX) / b.width, y: (c.y - b.minY) / b.height)
    }

    /// The pointer's shape, as the Mac shows it (the I-beam over text, the hand over a link, the
    /// resize arrows at an edge): read fifteen times a second while the phone's pointer is up —
    /// a few thousand pixels drawn and compared, nothing sent unless it changed — the current
    /// shape sent at once when it shows.
    private func followCursor(_ w: Watch, _ shown: Bool) {
        w.cursorTask?.cancel()
        w.cursorTask = nil
        guard shown, app.server.phones(with: MacCursor.feature).contains(w.peer) else { return }
        let server = app.server, peer = w.peer
        w.cursorTask = Task { @MainActor in
            let reader = MacCursorReader()
            while !Task.isCancelled {
                if let c = reader.changed() { await server.sendCursor(c, to: peer) }
                try? await Task.sleep(nanoseconds: 66_000_000)
            }
        }
    }

    /// The app in front, not Macrophone.
    static func frontApp() -> FrontApp? {
        guard let f = NSWorkspace.shared.frontmostApplication, let bid = f.bundleIdentifier,
              bid != Bundle.main.bundleIdentifier, f.activationPolicy == .regular else { return nil }
        return FrontApp(bundleID: bid, name: f.localizedName ?? bid)
    }
    private func tellPipe(_ w: Watch) { w.pipe?.set(words(w)) }

    // MARK: Pictures

    /// A new picture from the stream: the newest wins; it goes when the pacing allows.
    private func arrived(_ pixels: CVPixelBuffer, changed: Double, _ w: Watch) {
        if timing, Date().timeIntervalSince(w.hurriedAt) < 3, changed >= WatchPacing.sliver { print("[watch] frame from the window \(Int(Date().timeIntervalSince(w.hurriedAt) * 1000)) ms after the action, \(String(format: "%.3f", changed)) changed\(w.latest == nil ? "" : ", one waiting")"); fflush(stdout) }
        w.latest = pixels
        w.latestSeq &+= 1
        w.changedSince = min(1, w.changedSince + changed)
        w.changedSinceRead = max(w.changedSinceRead, changed)
        if w.sendTask == nil { w.sendTask = Task { [weak self] in await self?.drain(w) } }
    }

    /// Frames at the quick pace: video at thirty a second while the window changes a lot (twelve
    /// away from home), or pictures over the home network at ten — a JPEG is a few milliseconds
    /// to make and ~200 KB, easy for Wi-Fi; away from home, pictures keep the slower pace.
    private func quick(_ w: Watch) -> Bool { w.wantsVideo || !app.isRemote(w.peer) }
    private func rate(_ w: Watch) -> Int {
        if w.wantsVideo { return app.isRemote(w.peer) ? WindowStream.remoteVideoRate : WindowStream.videoRate }
        return app.isRemote(w.peer) ? WindowStream.pictureRate : WindowStream.quickPictureRate
    }

    /// The most frames that went in any one second.
    private static func peakPerSecond(_ times: [Date]) -> Int {
        var best = 0
        for (i, t) in times.enumerated() { best = max(best, times[i...].prefix { $0.timeIntervalSince(t) < 1 }.count) }
        return best
    }

    /// Sends pictures as they're due, newest first, until none is waiting.
    private func drain(_ w: Watch) async {
        while watches[w.peer] === w, !Task.isCancelled, let pixels = w.latest {
            let seq = w.latestSeq
            let interval = Date() < w.forceUntil ? 0 : WatchPacing.minimumInterval(changed: w.changedSince, quick: quick(w), rate: rate(w))
            if interval == .infinity { w.latest = nil; continue }
            let due = w.lastSentAt.addingTimeInterval(interval)
            if Date() < due { await w.pause(due.timeIntervalSinceNow); continue }
            // Only a picture that goes is made into an image (a copy of the window's pixels).
            guard let image = await Task.detached(priority: .utility, operation: { WindowStream.image(pixels) }).value else { w.latest = nil; continue }
            // The question it's asking: read after the picture is out (about once a second at most),
            // and the picture sent again with it when it changed.
            await send(image, w)
            if w.latestSeq == seq { w.latest = nil }
            if w.latest == nil, await readPrompt(w, image) { await send(image, w) }
        }
        w.sendTask = nil
    }

    /// Pictures from here on (this watch only): the chip is busy elsewhere or gave up. The stream
    /// gives BGRA for pictures: made again.
    private func pictures(_ w: Watch) {
        guard w.wantsVideo else { return }
        w.wantsVideo = false
        w.dropStream()
        w.wake()
    }

    /// The phone wants a frame that stands on its own (it started, came back, or lost one): the
    /// next frame is a keyframe — the last one again, when the window hasn't changed since.
    func keyframe(for peer: UUID) {
        watches[peer]?.pipe?.requestKeyframe()
    }

    /// The phone has this video frame.
    func seen(_ seq: Int, for peer: UUID) {
        watches[peer]?.pipe?.seen(seq)
    }

    /// The question is worth reading again: not within a second of the last read, and only once
    /// something bigger than a caret or a spinner changed since.
    private func promptDue(_ w: Watch) -> Bool {
        w.windowID != nil && Date().timeIntervalSince(w.promptAt) > 0.8 && (w.changedSinceRead >= WatchPacing.unreadable || w.promptAt == .distantPast)
    }

    /// Reads the question off the window (controls first — exact, Claude's question card — else
    /// the picture, only the conversation's column of it, so a sidebar of chats isn't read in).
    /// Not for a caret or a spinner: only once something bigger than that changed since the last
    /// read (text recognition takes a tenth of a second). Returns whether it changed.
    private func readPrompt(_ w: Watch, _ image: CGImage) async -> Bool {
        // The whole screen asks no one question: no answers to read.
        guard let wid = w.windowID, wid != WindowServer.desktopID, promptDue(w) else { return false }
        w.promptAt = Date()
        w.changedSinceRead = 0
        let t = DispatchTime.now()
        let pid = w.pid
        let ax = Paster.isTrusted ? await Task.detached(priority: .utility) { AXPrompt.read(pid: pid, windowID: wid) }.value : nil
        w.axPrompt = ax
        let column = shownFocus(w).map { max(0, Double($0.minX) - 0.04)...min(1, Double($0.maxX) + 0.02) }
        let p: WatchPrompt? = if let ax { ax.prompt } else { await PromptVision.read(image, column: column) }
        if timing { print("[watch] prompt(\(ax != nil ? "ax" : "vision")) \(Self.ms(t))"); fflush(stdout) }
        guard p != w.prompt else { return false }
        w.prompt = p
        tellPipe(w)
        return true
    }

    private func send(_ image: CGImage, _ w: Watch) async {
        let t = DispatchTime.now()
        // Encoding a window-sized JPEG takes a few milliseconds: off the main thread, so the menu,
        // the popup and a paste never wait on a picture.
        let remote = app.isRemote(w.peer)
        guard let data = await Task.detached(priority: .utility) { Self.encode(image, remote: remote) }.value else { return }
        let encoded = Self.ms(t)
        if w.frameMs.count < 2000 { w.frameMs.append(encoded) }
        w.seq += 1
        w.sentAt.append(Date())
        w.lastSentAt = Date()
        w.changedSince = 0
        w.forceUntil = .distantPast
        let frame = WatchFrame(seq: w.seq, jpeg: data, width: image.width, height: image.height,
                               appName: w.appName, bundleID: w.bundleID, focus: shownFocus(w), prompt: w.prompt, points: w.stream?.windowSize, cursor: cursorInWindow(w))
        // Waits until it's on the wire: a slow link gets fewer pictures, never a backlog.
        await app.server.send(.watchFrame(frame), to: w.peer)
        if timing { print("[watch] encode \(encoded) · send \(data.count / 1024) KB \(Self.ms(t) - encoded)"); fflush(stdout) }
    }

    /// Finds the window to show (once; again only when it's gone). Nil = found. A window the
    /// phone was looking at that has gone (closed, or its app quit — `find` marks those `closed`)
    /// is said to be closed only a beat later, still gone (Oct 19 2026, Sameer: "when I close a
    /// window, the app should just go back to the selector screen"): a window an app re-creates
    /// (a tab moving between windows) is found again meanwhile and nothing is said; a window
    /// that's only minimized or on another desktop never comes this way. After the phone's own
    /// Close there's no beat.
    private func resolve(_ w: Watch) async -> WatchState? {
        guard let r = await find(w) else { w.goneAt = nil; return nil }
        guard case let .unavailable(why, canReveal, true, notOpen) = r else { w.goneAt = nil; return r }
        // Never seen here: not a window that went, but one that wasn't there to begin with — and
        // when its app isn't running the phone hears so (`notOpen`, Nov 7 2026: an old list of
        // open apps on the phone asked for it) and shows the app as not open.
        guard w.sawWindow else { return .unavailable(why, canReveal: canReveal, notOpen: notOpen) }
        let now = Date()
        if w.goneAt == nil { w.goneAt = now }
        if now.timeIntervalSince(w.closeAskedAt) < 15 || now.timeIntervalSince(w.goneAt!) >= 1.2 {
            if w.lastState != r { app.log.add("watch: the window is closed") }
            return r
        }
        // The beat: nothing new said yet (the phone keeps its last picture); look again soon.
        Task { @MainActor [weak w] in
            try? await Task.sleep(nanoseconds: 1_300_000_000)
            w?.wake()
        }
        return w.lastState ?? .unavailable(why, canReveal: canReveal, notOpen: notOpen)
    }

    private func find(_ w: Watch) async -> WatchState? {
        // The whole screen: no app, no window to find.
        if DesktopWatch.isDesktop(w.target) {
            // Which display: the one the phone picked (its key), else the main one.
            MacDisplays.watch(key: Displays.key(of: w.target))
            w.windowID = WindowServer.desktopID
            w.pid = 0
            w.bundleID = nil
            // "Whole Screen — Studio Display" when the phone picked one of two or more.
            w.appName = Displays.key(of: w.target) != nil ? String(w.target.displayName.prefix(80)) : "Whole Screen"
            return nil
        }
        if let id = w.windowID, WindowServer.exists(id),
           NSRunningApplication(processIdentifier: w.pid).map({ !$0.isTerminated }) ?? false {
            return nil
        }
        w.windowID = nil
        switch w.target {
        case .clipboard:
            return .unavailable("Clipboard has no window — pick an app to watch it", canReveal: false)
        case .frontApp:
            guard let front = NSWorkspace.shared.frontmostApplication,
                  front.bundleIdentifier != Bundle.main.bundleIdentifier else {
                return .unavailable("No app is in front on your Mac", canReveal: false)
            }
            return await adopt(front, windowKey: nil, w)
        case let .app(bundleID, windowKey, name):
            guard let r = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first(where: { !$0.isTerminated }) else {
                let n = Paster.installedName(bundleID) ?? Paster.appName(fromTitle: name)
                return .unavailable("\(n)\(WatchState.notOpenSuffix)", canReveal: false, closed: true, notOpen: true)
            }
            return await adopt(r, windowKey: windowKey, w)
        }
    }

    private func adopt(_ r: NSRunningApplication, windowKey: String?, _ w: Watch) async -> WatchState? {
        let name = r.localizedName ?? "The app"
        w.pid = r.processIdentifier
        w.bundleID = r.bundleIdentifier
        w.appName = name
        if let windowKey, let id = CGWindowID(windowKey) {
            guard WindowServer.exists(id) else { return .unavailable("That \(name) window is closed", canReveal: false, closed: true) }
            w.windowID = id
            return nil
        }
        // The app: the window the person last typed in, else its front-most one.
        let mine = WindowServer.appWindows().filter { $0.pid == r.processIdentifier }.sorted { $0.z < $1.z }
        let hints = await app.scanner.hints(for: r.processIdentifier)
        if let last = hints.lastWindow, mine.contains(where: { $0.id == last }) {
            w.windowID = last
        } else if let composer = hints.windows.first(where: { c in mine.contains { $0.id == c.id } }) {
            w.windowID = composer.id
        } else if let first = mine.first {
            w.windowID = first.id
        } else if let id = Self.minimizedWindow(of: r, preferring: hints.lastWindow) {
            // Only minimized windows (the phone's Window › Minimize, or the yellow button): keep
            // that one, so the phone says so and "Show it on my Mac" brings it back up.
            w.windowID = id
        } else {
            return .unavailable("\(name) has no window open", canReveal: true, closed: true)
        }
        return nil
    }

    /// The app's minimized window (the one last typed in, when it's among them), which the
    /// window list leaves out.
    private static func minimizedWindow(of r: NSRunningApplication, preferring last: CGWindowID?) -> CGWindowID? {
        guard Paster.isTrusted else { return nil }
        let ids = AX.windows(AX.app(r.processIdentifier))
            .filter { AX.bool($0, kAXMinimizedAttribute) }
            .compactMap { AX.windowID($0) }
        if let last, ids.contains(last) { return last }
        return ids.first
    }

    private func refreshContent() async throws -> SCShareableContent {
        let c = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: false)
        content = c
        contentAt = Date()
        return c
    }

    /// The picked display (the main one unless the phone picked another), without Macrophone's own
    /// windows (its popup would show in the picture).
    private func desktopStream(_ w: Watch) async -> WindowStream? {
        let wanted = MacDisplays.watched
        guard let c = try? await refreshContent(),
              let display = c.displays.first(where: { $0.displayID == wanted }) ?? c.displays.first else { return nil }
        w.desktopDisplay = display.displayID
        w.desktopSize = CGDisplayBounds(display.displayID).size
        let mine = c.windows.filter { $0.owningApplication?.bundleIdentifier == Bundle.main.bundleIdentifier }
        return WindowStream(display: display, excluding: mine, maxWidth: maxWidth(for: w), maxRate: rate(w), video: w.wantsVideo)
    }

    private func scWindow(_ id: CGWindowID) async -> SCWindow? {
        if let c = content, Date().timeIntervalSince(contentAt) < 3, let w = c.windows.first(where: { $0.windowID == id }) { return w }
        guard let c = try? await refreshContent() else { return nil }
        return c.windows.first { $0.windowID == id }
    }

    /// The picture for the wire. A very large one is encoded again smaller, so a frame always
    /// fits the link.
    nonisolated static func encode(_ image: CGImage, remote: Bool = false) -> Data? {
        // Away from home the link is slower: a little more compression, a lower ceiling.
        guard let data = jpeg(image, quality: remote ? 0.45 : 0.6) else { return nil }
        if data.count > (remote ? 400_000 : 900_000), let smaller = jpeg(image, quality: 0.35) { return smaller }
        return data
    }

    nonisolated static func jpeg(_ image: CGImage, quality: Double) -> Data? {
        let out = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(out, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        return CGImageDestinationFinalize(dest) ? out as Data : nil
    }

    /// The place to type, as a fraction of the window (so the phone can centre on that column).
    nonisolated static func focusRect(pid: pid_t, windowID: CGWindowID, bundleID: String?) -> CGRect? {
        guard AXIsProcessTrusted() else { return nil }
        let ax = AX.app(pid)
        guard let win = AX.window(in: ax, id: windowID) else { return nil }
        let wf = AX.frame(win)
        guard wf.width > 50, wf.height > 50 else { return nil }
        let scan = ComposerFinder.scan(window: win, bundleID: bundleID, focused: AX.focused(in: ax), timeLimit: 0.3)
        guard let c = scan.composer ?? scan.best else { return nil }
        let f = c.frame.intersection(wf)
        guard !f.isNull, f.width > 20 else { return nil }
        return CGRect(x: (f.minX - wf.minX) / wf.width, y: (f.minY - wf.minY) / wf.height,
                      width: f.width / wf.width, height: f.height / wf.height)
    }

    // MARK: Actions

    func perform(_ action: WatchAction, for peer: UUID) {
        if action == .openScreenRecordingSettings {
            NSWorkspace.shared.open(Self.screenRecordingSettingsURL)
            app.log.add("watching: opened Screen Recording settings")
            return
        }
        act(on: peer, what: action.rawValue) { wid in
            switch action {
            case .returnKey: Keys.press(CGKeyCode(kVK_Return), flags: [])
            case .escape: Keys.press(CGKeyCode(kVK_Escape), flags: [])
            case .arrowUp: Keys.press(CGKeyCode(kVK_UpArrow), flags: [.maskNumericPad, .maskSecondaryFn])
            case .arrowDown: Keys.press(CGKeyCode(kVK_DownArrow), flags: [.maskNumericPad, .maskSecondaryFn])
            case .scrollUp, .scrollDown: await Self.scroll(window: wid, up: action == .scrollUp)
            case .reveal, .openScreenRecordingSettings: break
            }
        }
    }

    /// A key beyond Esc, the arrows and Return (⌃C, Tab, ⌘Return, F5, Home…), in the watched
    /// window — every key by name (`KeyCodes`, Oct 19 2026), with any modifier the phone holds.
    /// A key it doesn't know is ignored.
    func press(_ k: WatchKey, for peer: UUID) {
        guard KeyCodes.code(for: k.key) != nil else { return }
        // The poster logs and hurries the next frame itself (`onInput`); `act` only brings the
        // window forward.
        act(on: peer, what: "key", quiet: true) { [weak self] _ in self?.watches[peer]?.input.press(k) }
    }

    /// A key pressed down and held, or released (the app switcher: ⌘ held, Tab, ⌘ let go).
    func keyState(_ k: WatchKey, down: Bool, for peer: UUID) {
        guard KeyCodes.code(for: k.key) != nil else { return }
        act(on: peer, what: "key", quiet: true) { [weak self] _ in self?.watches[peer]?.input.keyState(k, down: down) }
    }

    /// What the phone's keyboard did, typed into the watched window (brought forward first, so
    /// the characters land where he's looking).
    func type(_ t: WatchTyping, for peer: UUID) {
        act(on: peer, what: "type", quiet: true) { [weak self] _ in self?.watches[peer]?.input.type(t) }
    }

    /// Readable text (Aa): size the watched window for the phone, or put it back. The next picture
    /// follows the new shape, and the place to type is read again.
    func fit(_ f: WatchFit, for peer: UUID) {
        guard let w = watches[peer] else { return }
        w.wantedFit = f
        // Not found yet: applied when it is (`look`).
        if w.windowID != nil { applyFit(w) }
    }

    private func applyFit(_ w: Watch) {
        guard let wid = w.windowID, wid != WindowServer.desktopID else { return }
        let f = w.wantedFit
        guard Paster.isTrusted else {
            app.log.add("watch fit skipped: Accessibility not granted")
            return
        }
        let r = WindowFit.apply(f, pid: w.pid, windowID: wid, record: w.fit)
        if f == .normal {
            w.fit = nil
            app.log.add("watch fit: the window is back to its own size")
        } else if let r {
            w.fit = r
            app.log.add("watch fit \(f.rawValue): \(Int(r.original.width))×\(Int(r.original.height)) → \(Int(r.applied.width))×\(Int(r.applied.height))")
        } else {
            app.log.add("watch fit \(f.rawValue): the window didn't take the size")
        }
        w.focusAt = .distantPast
        w.hurry()
        w.wake()
    }

    /// A swipe's steps and phases, and the pointer's moves, clicks and drags, straight from the
    /// link's receive loop (no main actor): to the watch's posters, which post them from their own
    /// queues. Accessibility and the lock are checked here, cheaply, as `act` does.
    nonisolated func directInput(_ peer: UUID, _ input: WatchInput) {
        postersLock.lock(); let poster = posters[peer]; let mouse = inputs[peer]; postersLock.unlock()
        switch input {
        case let .scroll(p, d): poster?.scroll(at: p, by: d)
        case let .phase(phase, p): poster?.phase(phase, at: p)
        case let .mouse(e):
            guard let mouse, InputGate.allowed else { return }
            mouse.mouse(e)
        }
    }

    /// A tap on the phone's picture: a click at that spot in the window.
    /// An answer tapped on the phone: the keys that give it, if the window still asks that question.
    func choose(_ promptID: String, index: Int, for peer: UUID) {
        // A question card: press its controls where they are; the window stays where it is.
        if let w = watches[peer], let p = w.prompt, p.id == promptID, p.style == .pressed, let ax = w.axPrompt {
            w.promptAt = .distantPast
            act(on: peer, what: "choose") { [weak self] _ in
                guard let pt = ax.point(for: index) else { self?.app.log.add("watch choose: the card's controls are gone"); return }
                await Self.click(at: pt)
                try? await Task.sleep(nanoseconds: 150_000_000)
                if !ax.pressSubmit() { self?.app.log.add("watch choose: Submit didn't press") }
            }
            return
        }
        guard let w = watches[peer], let p = w.prompt, p.id == promptID, let keys = p.keys(for: index) else {
            app.log.add("watch choose skipped: the window moved on")
            return
        }
        w.promptAt = .distantPast
        act(on: peer, what: "choose") { _ in
            for k in keys {
                switch k {
                case .up: Keys.press(CGKeyCode(kVK_UpArrow), flags: [.maskNumericPad, .maskSecondaryFn])
                case .down: Keys.press(CGKeyCode(kVK_DownArrow), flags: [.maskNumericPad, .maskSecondaryFn])
                case .returnKey: Keys.press(CGKeyCode(kVK_Return), flags: [])
                case let .character(c):
                    let fallback = c == "y" ? kVK_ANSI_Y : c == "n" ? kVK_ANSI_N : nil
                    guard let code = Keys.code(for: c) ?? fallback.map({ CGKeyCode($0) }) else { return }
                    Keys.press(code, flags: [])
                }
                // A beat between keys, so a menu redraws before the next arrow.
                try? await Task.sleep(nanoseconds: 60_000_000)
            }
        }
    }

    /// The Window menu: a size laid out on the window's own screen (it stays when watching stops —
    /// it was asked for), back to how it was, or the window's own minimize and close buttons.
    func windowCommand(_ c: WatchWindowCommand, for peer: UUID) {
        guard let w = watches[peer], let wid = w.windowID, wid != WindowServer.desktopID else { return }
        guard Paster.isTrusted else { app.log.add("watch window skipped: Accessibility not granted"); return }
        guard let win = AX.window(in: AX.app(w.pid), id: wid), AX.isAlive(win) else {
            app.log.add("watch window \(c.rawValue): the window isn't answering")
            return
        }
        switch c {
        case .minimize:
            _ = AX.set(win, kAXMinimizedAttribute, kCFBooleanTrue)
        case .close:
            if let b = AX.element(win, kAXCloseButtonAttribute) { _ = AXUIElementPerformAction(b, kAXPressAction as CFString) }
            // Gone after this is closed, no beat needed; the next look comes soon.
            w.closeAskedAt = Date()
            Task { @MainActor [weak w] in
                try? await Task.sleep(nanoseconds: 500_000_000)
                w?.wake()
            }
        case .restore:
            if let f = w.beforeWindowChanges, !AX.bool(win, "AXFullScreen") { _ = WindowFit.set(win, frame: f) }
            w.beforeWindowChanges = nil
        case .fill, .leftHalf, .rightHalf, .middle:
            guard !AX.bool(win, "AXFullScreen") else { app.log.add("watch window: it's full screen"); return }
            let now = AX.frame(win)
            if w.beforeWindowChanges == nil { w.beforeWindowChanges = w.fit?.original ?? now }
            // A size picked here takes over from Aa's, and isn't undone when watching stops.
            w.fit = nil
            w.wantedFit = .normal
            guard let area = WindowFit.visibleArea(around: now), let target = c.frame(in: area) else { return }
            _ = WindowFit.set(win, frame: target)
        }
        app.log.add("watch window \(c.rawValue)")
        w.wake()
    }

    /// Fit to iPhone: the window takes the phone's view's shape, as tall as the screen allows. Like
    /// the Window menu's sizes, it takes over from Aa and Back to How It Was undoes it.
    func fitToPhone(aspect: CGFloat, for peer: UUID) {
        guard let w = watches[peer] else { return }
        // Not found yet, or not streaming yet (the phone sends its view's shape with the watch
        // itself): taken before the first picture (`look`).
        guard let wid = w.windowID, w.stream != nil else { w.wantedShape = aspect; w.wake(); return }
        guard wid != WindowServer.desktopID else { return }
        // The sizes in between never reach the phone: its frames wait until the window has
        // settled at the new one.
        w.pipe?.holdForReshape()
        guard reshape(w, aspect: aspect) != nil else { return }
        w.reshapedAt = Date()
        w.focusAt = .distantPast
        w.hurry()
        w.wake()
    }

    // MARK: The window under the finger (Nov 9 2026)

    // Sameer: "the resizing needs to be as responsive as possible … it should look and feel like
    // we pulled the window of the app directly from the Mac and ran it on the iPhone". While his
    // finger drags the window's corner the phone sends the frame's shape every ~90 ms
    // (`watchShapeLive`); each is applied at once — no `holdForReshape`: every size in between
    // is streamed, the phone fits whatever arrives, so the app reflows under the finger as it
    // does under a Mac's pointer. At most one Accessibility resize per `WatchShape.macLiveInterval`
    // (an Electron window takes tens of milliseconds to take a size): a shape that comes sooner
    // waits as the one pending, the newest replacing it, and goes at the slot's end. The final
    // one (the release) goes the same way, and the drag gets one log line of numbers.

    /// A shape from the finger: applied now, or the newest waiting for the throttle's next slot.
    func fitToPhoneLive(aspect: CGFloat, final: Bool, for peer: UUID) {
        guard let w = watches[peer] else { return }
        guard let wid = w.windowID, w.stream != nil else { w.wantedShape = aspect; w.wake(); return }
        guard wid != WindowServer.desktopID else { return }
        if w.liveShapesSince == nil {
            w.liveShapesSince = Date()
            w.liveShapeStats = w.pipe?.snapshot()
        }
        w.liveShapes += 1
        let wait = WatchShape.macLiveInterval - Date().timeIntervalSince(w.liveShapeAppliedAt)
        if wait <= 0 {
            applyLiveShape(w, aspect: aspect)
        } else {
            w.liveShapePending = aspect
            if w.liveShapeTask == nil {
                w.liveShapeTask = Task { @MainActor [weak self, weak w] in
                    try? await Task.sleep(nanoseconds: UInt64(max(0, wait) * 1e9))
                    guard let self, let w, !Task.isCancelled else { return }
                    w.liveShapeTask = nil
                    if let p = w.liveShapePending { w.liveShapePending = nil; self.applyLiveShape(w, aspect: p) }
                }
            }
        }
        guard final else { return }
        // The release: the drag's one line, numbers only.
        let n = w.liveShapes, since = w.liveShapesSince.map { Date().timeIntervalSince($0) } ?? 0
        let from = w.liveShapeFirstWidth.map { Int($0) } ?? 0
        let to = w.windowBounds.map { Int($0.width) } ?? 0
        var streamed = ""
        if let before = w.liveShapeStats, let now = w.pipe?.snapshot() {
            streamed = " · \(now.keyframes - before.keyframes) keyframes, \(max(0, now.bytes - before.bytes) / 1024) KB streamed"
        }
        app.log.add("watch live shape: \(from) → \(to) px wide, \(n) shapes in \(String(format: "%.1f", since)) s\(streamed)")
        w.liveShapes = 0
        w.liveShapesSince = nil
        w.liveShapeFirstWidth = nil
        w.liveShapeStats = nil
    }

    /// One live shape onto the window, and the stream onto the size it took, straight away — not
    /// at the loop's next look (a quarter second to a second and a half away).
    private func applyLiveShape(_ w: Watch, aspect: CGFloat) {
        w.liveShapeAppliedAt = Date()
        if w.liveShapeFirstWidth == nil { w.liveShapeFirstWidth = w.windowBounds?.width }
        guard let (_, took) = reshape(w, aspect: aspect, quiet: true) else { return }
        w.windowBounds = CGRect(origin: w.windowBounds?.origin ?? took.origin, size: took.size)
        if let s = w.stream, w.area == nil {
            let width = maxWidth(for: w)
            Task { await s.resize(to: took.size, maxWidth: width) }
        }
        w.focusAt = .distantPast
        w.hurry()
        w.wake()
    }

    /// The window takes the phone's view's shape, as tall as the screen allows; returns the frame
    /// asked for (nil when it couldn't be).
    @discardableResult
    private func reshape(_ w: Watch, aspect: CGFloat) -> CGRect? {
        reshape(w, aspect: aspect, quiet: false)?.asked
    }

    /// `quiet`: a live shape — no log line per shape (the drag gets one at its end).
    private func reshape(_ w: Watch, aspect: CGFloat, quiet: Bool) -> (asked: CGRect, took: CGRect)? {
        guard let wid = w.windowID, wid != WindowServer.desktopID else { return nil }
        guard Paster.isTrusted else { app.log.add("watch fit to iPhone skipped: Accessibility not granted"); return nil }
        guard let win = AX.window(in: AX.app(w.pid), id: wid), AX.isAlive(win), !AX.bool(win, "AXFullScreen") else {
            app.log.add("watch fit to iPhone: the window isn't answering")
            return nil
        }
        let now = AX.frame(win)
        if w.beforeWindowChanges == nil { w.beforeWindowChanges = w.fit?.original ?? now }
        w.fit = nil
        w.wantedFit = .normal
        guard let area = WindowFit.visibleArea(around: now),
              let target = WatchShape.frame(aspect: aspect, window: now, in: area) else { return nil }
        _ = WindowFit.set(win, frame: target)
        // What the window took (an app with a smallest size keeps it): a shape off the phone's shows
        // as bars beside the picture, so the log says both.
        let took = AX.frame(win)
        if !quiet { app.log.add("watch fit to iPhone: \(Int(now.width))×\(Int(now.height)) → \(Int(target.width))×\(Int(target.height)), took \(Int(took.width))×\(Int(took.height))") }
        return (target, took)
    }

    /// A press and hold (or a two-finger tap) on the phone's picture: a right-click there. (A
    /// phone from before "mouse"; a newer one sends `watchMouse` straight to the poster.)
    func rightClick(_ p: CGPoint, for peer: UUID) {
        mouse(WatchMouseEvent(.click, at: p, right: true), for: peer)
    }

    /// A tap on the phone's picture: a click there (a phone from before "mouse").
    func click(_ p: CGPoint, for peer: UUID) {
        mouse(WatchMouseEvent(.click, at: p), for: peer)
    }

    /// The old click and right-click messages, onto the poster — the same quick path a newer
    /// phone's `watchMouse` takes from the receive loop.
    private func mouse(_ e: WatchMouseEvent, for peer: UUID) {
        guard let w = watches[peer], w.windowID != nil else { return }
        guard Paster.isTrusted else { app.log.add("watch click skipped: Accessibility not granted"); return }
        guard !StayAwake.isLocked else { app.log.add("watch click skipped: the Mac is locked"); return }
        w.input.mouse(e)
        if w.windowID == WindowServer.desktopID { tellPipe(w); w.pipe?.sendWords() }
    }

    /// What's on top at a point on screen, brought forward when it's an app's window (with its app);
    /// the menu bar, the Dock, the desktop's icons, a menu or any other part of the system is left
    /// as it is — the click goes straight to it (Sameer: "interact with any part of the Mac. The
    /// tool bar, icons, things on desktop. Everything"). Waits only when something was raised, and
    /// only until it's in front (at most 0.2 s).
    private static func raiseWindow(at p: CGPoint) async {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] else { return }
        let me = ProcessInfo.processInfo.processIdentifier
        for w in list {
            guard let b = w[kCGWindowBounds as String] as? [String: Any],
                  let rect = CGRect(dictionaryRepresentation: b as CFDictionary), rect.contains(p),
                  (w[kCGWindowAlpha as String] as? Double ?? 1) >= 0.05,
                  let pid = w[kCGWindowOwnerPID as String] as? pid_t, pid != me else { continue }
            // The topmost thing there: only an ordinary app window is brought forward.
            guard (w[kCGWindowLayer as String] as? Int) == 0, let id = w[kCGWindowNumber as String] as? CGWindowID,
                  let app = NSRunningApplication(processIdentifier: pid), app.activationPolicy == .regular else { return }
            if NSWorkspace.shared.frontmostApplication?.processIdentifier == pid,
               WindowServer.appWindows().first(where: { $0.z == 0 })?.id == id { return }
            let ax = AX.app(pid)
            if let win = AX.window(in: ax, id: id) { AX.raise(win, app: ax) }
            AX.bringToFront(app)
            for _ in 0..<10 where NSWorkspace.shared.frontmostApplication?.processIdentifier != pid {
                try? await Task.sleep(nanoseconds: 20_000_000)
            }
            return
        }
    }

    /// What the phone asked for, running or waiting its turn.
    private var actChain: Task<Void, Never>?

    /// Brings the watched window forward if it isn't already the front one, does `body`, and
    /// shows the result: the next picture the window gives goes at once (a swipe's scrolling
    /// keeps its pace — ten pictures a second would swamp the link).
    ///
    /// One at a time, in the order asked (`actChain`): each used to run in a task of its own, and
    /// the first one after the window fell behind waits to bring it forward — so the keys typed
    /// behind it (or a key's release behind its press) could run first.
    private func act(on peer: UUID, what: String, quiet: Bool = false, _ body: @escaping @MainActor (CGWindowID) async -> Void) {
        guard let w = watches[peer], let wid = w.windowID else { return }
        guard Paster.isTrusted else {
            app.log.add("watch \(what) skipped: Accessibility not granted")
            return
        }
        // A locked Mac: a key or a click would land on the lock screen.
        guard !StayAwake.isLocked else {
            app.log.add("watch \(what) skipped: the Mac is locked")
            return
        }
        // The whole screen: nothing to bring forward — the click lands where it lands, a key goes to
        // whatever is in front.
        let previous = actChain
        if wid == WindowServer.desktopID {
            actChain = Task { [weak self] in
                await previous?.value
                if !quiet { w.hurry() }
                await body(wid)
                if !quiet { self?.app.log.add("watch \(what) (whole screen)") }
                w.wake()
            }
            return
        }
        guard let running = NSRunningApplication(processIdentifier: w.pid), !running.isTerminated else { return }
        let name = w.appName
        actChain = Task { [weak self] in
            await previous?.value
            let recently = quiet && Date().timeIntervalSince(w.inFrontAt) < 1
            // A companion in front (the Open panel a service draws over it, a sheet) counts as the window.
            let frontPid = NSWorkspace.shared.frontmostApplication?.processIdentifier
            let companionIDs = Set(w.companions.map(\.id))
            let inFront = recently || ((frontPid == running.processIdentifier || w.companions.contains { $0.pid == frontPid })
                && WindowServer.appWindows().first { $0.z == 0 }.map { $0.id == wid || companionIDs.contains($0.id) } == true)
            if inFront { w.inFrontAt = Date() }
            if !inFront || what == WatchAction.reveal.rawValue {
                do { _ = try await Paster.bringToFront(running, windowID: wid, required: true, name: name) } catch {
                    self?.app.log.add("watch \(what): window didn't come forward")
                    return
                }
            }
            if !quiet { w.hurry() }
            await body(wid)
            // An answer or a Return from the phone: this window is a chat waiting for its answer.
            if ["returnKey", "choose", "key-return"].contains(what) { self?.app.replies.engaged(windowID: wid, bundleID: w.bundleID) }
            if !quiet { self?.app.log.add("watch \(what)") }
            w.wake()
        }
    }

    /// A click at a point on screen (a question card's control): a move, a down and an up, eight
    /// milliseconds apart; the pointer goes back where it was a tenth of a second later, by a
    /// timer — nothing waits on it.
    private static func click(at pt: CGPoint) async {
        let original = CGEvent(source: nil)?.location
        let src = CGEventSource(stateID: .hidSystemState)
        CGEvent(mouseEventSource: src, mouseType: .mouseMoved, mouseCursorPosition: pt, mouseButton: .left)?.post(tap: .cghidEventTap)
        let down = CGEvent(mouseEventSource: src, mouseType: .leftMouseDown, mouseCursorPosition: pt, mouseButton: .left)
        down?.setIntegerValueField(.mouseEventClickState, value: 1)
        down?.post(tap: .cghidEventTap)
        try? await Task.sleep(nanoseconds: 8_000_000)
        let up = CGEvent(mouseEventSource: src, mouseType: .leftMouseUp, mouseCursorPosition: pt, mouseButton: .left)
        up?.setIntegerValueField(.mouseEventClickState, value: 1)
        up?.post(tap: .cghidEventTap)
        if let original {
            DispatchQueue.global(qos: .userInteractive).asyncAfter(deadline: .now() + 0.1) { CGWarpMouseCursorPosition(original) }
        }
    }

    /// A page of scrolling over the window's middle, as a few smooth steps. The pointer is moved
    /// there for the scroll and put back.
    private static func scroll(window id: CGWindowID, up: Bool) async {
        guard let bounds = WindowServer.appWindows().first(where: { $0.id == id })?.bounds else { return }
        let center = CGPoint(x: bounds.midX, y: bounds.midY)
        let original = CGEvent(source: nil)?.location
        CGWarpMouseCursorPosition(center)
        let step = Int32(max(40, bounds.height * 0.12)) * (up ? 1 : -1)
        for _ in 0..<5 {
            let e = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: step, wheel2: 0, wheel3: 0)
            e?.location = center
            e?.post(tap: .cghidEventTap)
            try? await Task.sleep(nanoseconds: 16_000_000)
        }
        try? await Task.sleep(nanoseconds: 80_000_000)
        if let original { CGWarpMouseCursorPosition(original) }
    }
}

/// Input from the phone, to the watch's pipe and stream, from whatever queue it arrives on (Nov 10
/// 2026): the pipe sends every changed frame for two seconds, the stream measures on a finer grid.
final class TouchRelay: @unchecked Sendable {
    private let lock = NSLock()
    private weak var pipe: VideoPipe?
    private weak var stream: WindowStream?

    func set(pipe: VideoPipe?, stream: WindowStream?) {
        lock.lock(); self.pipe = pipe; self.stream = stream; lock.unlock()
    }

    func now() {
        lock.lock(); let p = pipe, s = stream; lock.unlock()
        p?.touched()
        s?.touched()
    }
}
