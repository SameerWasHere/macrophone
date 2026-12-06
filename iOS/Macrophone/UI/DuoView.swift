import MacrophoneKit
import SwiftUI
import UIKit

// The iPhone Duo (Oct 25 2026, Sameer: "Everything we built needs to work well on the front
// screen and then we need to come up with an epic inside screen experience … like a little
// MacBook with the window or full screen taking up the full half when partially folded and the
// bottom half being trackpad or keyboard or mic to control it"). The cover screen keeps the
// phone's layout (`MainView.phoneBody`). The inner screen is 669 × 951 with the fold along the
// middle of its long side, so a half is the cover's size (his phone's log, Nov 1 2026: `laptop
// (105°, 669×835)`, `book (174°, 867×635)`): upright the fold runs across, on its side it runs
// down. Four poses, one rule (Nov 1 2026, Sameer: "it's all about consistency … the same toggles
// … The only thing that changes is that there is now more to view"): **the half that was the
// cover goes on being the cover** — the same Send to, switches, Thread and mic, the same buttons
// in the vertical bar where there is one — **and the other half is the more there is to see: the
// Mac.**
//
//   laptop               upright, the hinge across — a little MacBook. The top half IS the Mac's
//   (and flat, upright)  screen: the picture alone, just under the status bar; nothing over it.
//                        The bottom half is the deck: one mode at a time taking its room — the
//                        trackpad, the mic with the Thread across the half, or the iOS keyboard —
//                        then the modes as a labelled control and the window's header (the name
//                        and menu, Sound, Mac Controls, Pan | Scroll, zoom out, Window, Done) at
//                        its foot; a question's answers a row at its top. Nothing in hand: the
//                        picked app's window live on top (the glance), the cover's own view below.
//                        Flat and upright it is the same layout (the fold is in the same place), so
//                        folding it moves nothing
//   book                 on its side, the hinge up and down — the Mac on the left page, the deck
//   (and flat, on its    on the right: the laptop's modes, one at a time filling the page, the
//   side)                same mode bar at its foot (the right thumb's); nothing in hand: the
//                        glance left, the cover's view right — what the phone opens to. Folded
//                        or flat, one layout
//
// Done on the inner screen is the glance, not a closed window (`Watcher.glance`): the picked
// app's window stays live and big, its controls put away, Show it here to take it in hand again —
// and folding the screen (the laptop, the book) takes it in hand by itself. Nothing sits on the
// fold: every pose splits at the fold's region (`FoldHalves`, the inactive region when flat).
// Turning the screen cross-fades the layouts; folding it moves nothing. Every pose keeps the state — the window, the zoom (kept per app), the carousel's
// page, a dictation under way, a sheet.

/// The Duo's measures.
enum DuoLook {
    /// The mic on a folded deck: a half of the screen to itself, so the disc is a size up from the
    /// phone's 92 (not a cartoon — the glyph and the ring grow with it).
    static let deckMic: CGFloat = 112
    /// The Thread across a folded deck: its slot.
    static let deckThread: CGFloat = 96
    /// The least room over the Thread (the modes are a row of their own at the deck's foot).
    static let deckThreadTop: CGFloat = 8
    /// The mic button with its status line under it, as the carousel stacks them.
    static func micGroup(_ mic: CGFloat) -> CGFloat { 8 + mic * 1.25 + 28 }
    /// The mic and the Thread's slot a deck's mode room holds whole: a size up where it can, the
    /// phone's 92 and a 56 pt Thread where it's short, smaller still only in a sliver.
    static func deckMicFit(_ room: CGFloat) -> (mic: CGFloat, slot: CGFloat) {
        if room >= deckThreadTop + deckThread + micGroup(deckMic) { return (deckMic, deckThread) }
        if room >= deckThreadTop + 56 + micGroup(92) { return (92, 56) }
        let mic: CGFloat = room >= deckThreadTop + 36 + micGroup(80) ? 80 : 64
        return (mic, max(28, min(56, room - deckThreadTop - micGroup(mic))))
    }
    /// A folded half's screen: no bezel, as on every screen since Nov 8 2026 (the Mac's window,
    /// not a screen showing it).
    static let halfBezel: CGFloat = 0
    static let halfCorner: CGFloat = 0
    /// Open flat and upright (Nov 1 2026, Sameer: "fully open in portrait mode it should have a
    /// different view with an even bigger window. The half view rule should only be of the laptop
    /// mode"): the deck under the window is this tall with a window in hand — the header, the
    /// modes, a question's answers and the phone's mic with its Thread, each whole (Nov 7 2026: at
    /// 300 the mic was cut at the screen's foot) — and taller at rest (the cover's view).
    static let flatDeck: CGFloat = 372
    static let flatDeckAtRest: CGFloat = 430

    /// The screen's own rounded corner, and how far a picture at the screen's edge sits in from
    /// it so the curve never cuts it — r·(1 − 1/√2) — its corner concentric (Nov 1 2026, Sameer:
    /// "part of the Mac window gets cut off by the rounded edges of the duo screen").
    /// The inner screen's corner: 55 pt on every corner (the Duo's device profile, `iPhone
    /// Duo.simdevicetype` — public data; reading it off the screen would be private API).
    // (An iPad's corner is 18 pt: nothing of a picture a margin in is ever under it, so the
    // margins there are the deck's own 12 — Nov 18 2026.)
    @MainActor static var displayCorner: CGFloat { Device.isPad ? 18 : 55 }
    @MainActor static var edgeInset: CGFloat { Device.isPad ? uprightMargin : ceil(displayCorner * (1 - 1 / 2.squareRoot())) }
    /// Square, like the window it shows (the inset alone keeps the screen's curve off it).
    static let edgeCorner: CGFloat = 0
    /// Upright, the window under the status bar: the gap over it, and the margins either side —
    /// the deck's own, so the window, the answers and the modes line up.
    static let uprightTop: CGFloat = 6
    static let uprightMargin: CGFloat = 12
    /// Typing (Nov 7 2026, round 3): the breath between the Mac's picture and the keyboard's bar
    /// where the keyboard reaches up into the Mac's room, and the least of the Mac's room at rest
    /// the keyboard may leave — the picture's foot gives way, never its width, its scale or its
    /// top, and never down to a sliver.
    static let keyboardGap: CGFloat = 8
    static let typingMacFloor: CGFloat = 0.5

    /// In hand, the Mac's page is the picture alone, out to the page's physical edges (Nov 16
    /// 2026, Sameer: "absolute to the edge of every orientation … more like a mini laptop"): the
    /// screen's sides and — on its side — its foot, and the fold's own line. Only its top keeps
    /// this band, so the screen's rounded corners cut no more of a title bar or a menu bar than
    /// full screen's do (`MainView.fittedTop`: 21 pt, the corner point of a picture 12 pt in).
    @MainActor static var edgeTop: CGFloat { cornerClear(side: uprightMargin) }

    /// How far below the screen's top edge a square picture `side` points in from the sides sits
    /// so its top corners are just clear of the screen's rounded corners (on the curve, not past).
    @MainActor static func cornerClear(side: CGFloat) -> CGFloat {
        if Device.isPad { return side >= uprightMargin ? uprightMargin : displayCorner }
        let r = displayCorner, dx = max(0, r - side)
        return ceil(r - (max(0, r * r - dx * dx)).squareRoot())
    }
}

extension MainView {
    // MARK: On its side: the book, and laid flat (951 × 669 points, the vertical bar trailing)

    /// The inner screen on its side, folded (the book) or flat — one layout (Nov 7 2026): the
    /// fold is in the same place either way, so folding the open screen into the book, or opening
    /// the book flat, moves nothing. (Two layouts cross-faded there: two copies of the window at
    /// two zooms, and the mic flying in from the screen's corner.) The Mac on the left page — the
    /// window in hand, the picture alone out to the page's edges (Nov 16 2026; its name and the
    /// answers are rows on the right page's deck), or the glance — and
    /// the right page the cover's: its own view at rest (Nov 1 2026, Sameer: "the view that is on
    /// the out screen should be what I see on the right half on the open duo screen with more
    /// content on the left side"), the deck down it with a window in hand.
    var sideBody: some View {
        GeometryReader { geo in
            // A regular iPhone on its side: the side away from the camera's island has a safe
            // area with nothing in it; the deck runs out into it, to a margin from the edge.
            let reach = posture.phoneOnSide && !islandTrailing ? max(0, geo.safeAreaInsets.trailing - 14) : 0
            let h = posture.halves(for: .book, in: CGSize(width: geo.size.width + reach, height: geo.size.height))
            // The left page meets the screen's rounded corners on three sides: the picture sits in
            // from them, so the curve never cuts the window's title bar or the answers under it.
            let inset = DuoLook.edgeInset
            // Typing: the keyboard rises over the foot of both pages (iOS splits its keys at the
            // hinge), and the book stays a book (Nov 7 2026, round 3): each page keeps its width
            // and the crease between them, and only their heights give way, down to the
            // keyboard's top, in the keyboard's own motion (`keysUp` and `keyboardRoom` change
            // inside it). The Mac's window had taken the whole width over the keyboard — the
            // picture stretched across the crease at twice the zoom each time, and the deck
            // vanished. The deck ends at the keyboard too and stays in the tree: the keyboard's
            // field lives in it. A moment's change, so the Mac's window isn't reshaped for it.
            let typing = typingOver
            // In hand (Nov 16 2026) the left page is the picture alone, out to the page's physical
            // edges: the screen's left edge and its foot (past the safe area, as full screen
            // goes; the home indicator may sit over it), the fold's own line on the right, and
            // at the top only the band that keeps the screen's corners off a title bar
            // (`DuoLook.edgeTop`). The glance at rest keeps its place in from the corners.
            let hand = watcher.isShowing
            let safe = geo.safeAreaInsets
            // Only the Mac's own screen fitted to the phone runs past the corners (its corners
            // hold wallpaper and a menu bar's ends). A window keeps clear of them (Nov 17 2026,
            // Sameer on his Duo: "a weird black bar at the top and the bottom is getting blocked
            // by the curve of the phone"): 12 pt in from the side, 21 from the top and the foot —
            // the most a square picture can have with none of it under the 55 pt curve — and no band.
            let bleeds = macPageBleeds
            let clear = DuoLook.uprightMargin
            // A regular iPhone on its side: the camera's island is on one side; the picture
            // stays in from it and goes out to the margin on the other.
            let island = posture.phoneOnSide && safe.leading > clear && islandLeading
            let left = island ? 0 : hand ? (bleeds ? 0 : clear) - safe.leading : inset
            let top = hand ? DuoLook.edgeTop - safe.top : inset
            let right = hand ? (h.mac.maxX + h.deck.minX) / 2 : h.mac.width
            let foot = hand ? geo.size.height + safe.bottom - (bleeds ? 0 : DuoLook.edgeTop) : geo.size.height - inset
            let pageWidth = max(0, right - left)
            let restHeight = max(0, foot - top)
            let pageHeight = typing ? max(0, min(restHeight, keyboardTop(in: geo) - top - DuoLook.keyboardGap)) : restHeight
            let gap = max(0, h.deck.minX - h.mac.maxX)
            let deckHeight = typing ? max(0, min(geo.size.height, keyboardTop(in: geo))) : geo.size.height
            HStack(alignment: .top, spacing: 0) {
                // (Full Screen is in the vertical bar here, with the window's other buttons.)
                DuoMacHalf(main: self, vertical: true, room: CGSize(width: pageWidth, height: restHeight))
                    .frame(width: pageWidth, height: pageHeight)
                    .padding(.leading, left)
                    .padding(.top, top)
                    // The page keeps its column; the picture in hand runs out of it to the edges.
                    .frame(width: h.mac.width, height: geo.size.height, alignment: .topLeading)
                    .background(alignment: .topLeading) {
                        if bleeds {
                            macTopBand(width: pageWidth, height: DuoLook.edgeTop, screen: CGSize(width: geo.size.width + safe.leading + safe.trailing, height: geo.size.height + safe.top + safe.bottom))
                                .padding(.leading, left)
                                .padding(.top, -safe.top)
                        }
                    }
                Color.clear.frame(width: gap)
                // (A regular iPhone on its side, at rest: the column runs up beside the bar.)
                let lift = posture.phoneOnSide && !hand ? max(0, safe.top - 6) : 0
                DuoDeck(main: self, vertical: true)
                    .frame(width: max(0, geo.size.width + reach - h.deck.minX), height: deckHeight + lift, alignment: .top)
                    .clipped()
                    .padding(.top, -lift)
            }
            .frame(width: geo.size.width + reach, height: geo.size.height, alignment: .topLeading)
            .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
            .animation(Motion.pick(Motion.settle, reduce: reduceMotion), value: h)
        }
        // The keyboard rises over both pages: laid out from its own frame (`keyboardTop`).
        .ignoresSafeArea(.keyboard)
        .animation(Motion.pick(Motion.settle, reduce: reduceMotion), value: watcher.isShowing)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(posture.pose.spoken)
    }

    // MARK: The laptop (upright: the hinge across — folded, or flat)

    /// The Mac's page runs out past the screen's rounded corners: only for the Mac's own screen
    /// fitted to the phone, in hand. A window stays clear of the corners, whole.
    // (Nov 17 2026: off for the fitted Whole Screen too — on his Duo the band read as a black bar
    // and the curve cut the foot. Everything in hand stays clear of the corners.)
    var macPageBleeds: Bool { false }

    /// On its side, the end the camera's island is at (`Posture.island`).
    var islandLeading: Bool { posture.island == .leading }
    var islandTrailing: Bool { posture.island == .trailing }

    /// The keyboard page is up with a window in hand.
    var keyboardUp: Bool { watcher.isShowing && input.page == .keyboard }
    /// …and its keyboard has risen: what it covers gives way, in the keyboard's own motion
    /// (`MacInput.keysUp` changes on the keyboard's curve). Until then the page keeps its room.
    var typingOver: Bool { keyboardUp && input.keysUp }

    /// The keyboard's top edge in a view laid out ignoring it (its room is from the screen's foot;
    /// the view's foot is the home indicator's line above it). Read from the keyboard's own frame,
    /// never assumed: the iOS keyboard with its predictions is taller than any deck.
    func keyboardTop(in geo: GeometryProxy) -> CGFloat {
        geo.size.height + geo.safeAreaInsets.bottom - input.keyboardRoom
    }

    var laptopBody: some View {
        GeometryReader { geo in
            let h = posture.halves(for: .laptop, in: geo.size)
            // Flat and upright there's no fold to keep to: the window takes all but the deck.
            let flat = posture.pose == .open(landscape: false)
            // The room at rest — the Mac's half, the fold, the deck — which the keyboard never
            // changes. Flat and upright with a window in hand the deck is one height whatever its
            // mode (the tallest's: the header, the modes, a question's answers and the mic with
            // its Thread), so changing mode, a question coming or going, never moves the window.
            // In hand (Nov 16 2026) the Mac's half is the picture alone from the screen's left
            // edge to its right, down to the fold's own line — the middle of the fold's band —
            // with nothing between it and the fold; only the band at its top stays
            // (`uprightPictureTop`). The deck keeps its place and its margins. The glance at rest
            // is where it was.
            let hand = watcher.isShowing
            let side: CGFloat = macPageBleeds ? 0 : DuoLook.uprightMargin
            let bleed: CGFloat = hand ? max(0, h.deck.minY - h.mac.maxY) / 2 : 0
            let restGap: CGFloat = flat ? 10 : h.deck.minY - h.mac.maxY - bleed
            // In hand, flat upright's deck is at least as tall as the keyboard and its bar (402 pt
            // on the simulator, measured — `flatUprightKeyboard`): the keyboard rises over the deck
            // alone and the window keeps its frame.
            let flatHand = max(DuoLook.flatDeck, KeyboardTextView.flatUprightKeyboard - geo.safeAreaInsets.bottom - restGap)
            // In hand, flat upright gives the Mac the laptop's half exactly (Nov 8 2026, round 2 —
            // Sameer's call on the fold): the window's shape is the same folded or flat, so a
            // fold between them reshapes nothing. The deck gets the rest (never less than the
            // keyboard needs, `flatHand`, so the window stays whole with either keyboard).
            let flatHandDeck = max(geo.size.height - h.mac.height - bleed - restGap, flatHand)
            let restDeck = flat ? (watcher.isShowing ? flatHandDeck : min(geo.size.height * 0.52, DuoLook.flatDeckAtRest)) : h.deck.height
            let restMac = flat ? geo.size.height - restDeck - restGap : h.mac.height + bleed
            // The keyboard up (Nov 7 2026, round 3): the top half is the Mac's screen, and a
            // Mac's screen doesn't move for a keyboard — its width, its scale and its top edge
            // stay. The deck ends at the keyboard's top (in the tree still: the keyboard's field
            // lives in it); where the keyboard reaches up past the fold the Mac's frame gives it
            // the room from its foot only, in the keyboard's own motion, never below half of what
            // it had. (It used to take everything above the keyboard: the Whole Screen was
            // re-measured from the shorter room and shrank, re-centred, by a hundred points.) A
            // moment's change: the Mac's window isn't reshaped for it.
            let keysTop = typingOver ? keyboardTop(in: geo) : nil
            // A keyboard that stops at the Mac's foot or below (the laptop: its frame starts at the
            // hinge's band; flat upright: under the deck made for it) takes nothing from it.
            let macHeight = keysTop.map { $0 >= restMac - 0.5 ? restMac : max(min(restMac, $0 - DuoLook.keyboardGap), (restMac * DuoLook.typingMacFloor).rounded()) } ?? restMac
            let gap = keysTop.map { min(restGap, max(0, $0 - macHeight)) } ?? restGap
            // What's left of the deck over a keyboard shorter than it (Mac Keys before iOS's keyboard
            // has been measured there): nothing rather than a sliver of the mode bar.
            let deckHeight = keysTop.map { $0 - macHeight - gap < 60 ? 0 : $0 - macHeight - gap } ?? restDeck
            VStack(spacing: 0) {
                // The Mac's screen: the picture as big as the half allows, in from the screen's
                // rounded corners so none of it is cut (Nov 1 2026, Sameer: "the view window
                // should take up the whole top half … as if the duo was a mini Mac").
                if let whole = wholeScreenSize(in: CGSize(width: geo.size.width, height: restMac)) {
                    // The whole screen: all of it, as big as it goes — the half's own shape is
                    // taller than a Mac's display, so the frame takes the picture's shape (no
                    // bars), its foot on the fold, its top corners clear of the screen's. Sized
                    // from the room at rest; the keyboard's band hides its foot (the frame
                    // shortens from the bottom, clipped) rather than shrinking it.
                    DuoMacHalf(main: self, vertical: false, room: whole, edge: true)
                        .frame(width: whole.width, height: whole.height)
                        .frame(maxWidth: .infinity, alignment: .bottom)
                        .frame(height: max(0, restMac), alignment: .bottom)
                        .frame(height: max(0, macHeight), alignment: .top)
                        .clipped()
                } else {
                    // In hand from the screen's top edge (the status bar hidden), just clear of
                    // its rounded corners; at rest just under the status bar. The deck's margins
                    // either side: the same top on every path — in hand or the glance, the
                    // keyboard up or the mic open. The keyboard shortens the frame from its foot:
                    // the viewer keeps its zoom and the bottom if it showed.
                    DuoMacHalf(main: self, vertical: false, room: CGSize(width: geo.size.width - 2 * side, height: restMac - uprightPictureTop), edge: true)
                        .padding(.horizontal, side)
                        .padding(.top, uprightPictureTop)
                        .frame(height: max(0, macHeight), alignment: .top)
                }
                // The fold: nothing sits here.
                Color.clear.frame(height: max(0, gap))
                DuoDeck(main: self, vertical: false)
                    .frame(height: max(0, deckHeight), alignment: .top)
                    // Nothing of it may spill up over the window (typing: it ends at the keys).
                    .clipped()
            }
            .frame(width: geo.size.width, height: geo.size.height, alignment: .top)
            // The band over the picture in hand: the Mac's own desktop, as full screen draws it.
            .background(alignment: .top) {
                if macPageBleeds { macTopBand(width: geo.size.width, height: uprightPictureTop, screen: geo.size) }
            }
            .animation(Motion.pick(Motion.settle, reduce: reduceMotion), value: h)
            // A window coming into hand (or going back to the glance) moves the fold's line on a
            // flat screen: the window grows to its new size on the same spring, never jumps.
            .animation(Motion.pick(Motion.settle, reduce: reduceMotion), value: watcher.isShowing)
        }
        // The keyboard rises over the deck; with it up the window takes what's above it
        // (`keyboardTop`), on the keyboard's curve — laid out here, not by the safe area, which
        // came a pass apart from the page and moved the window twice.
        .ignoresSafeArea(.keyboard)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(posture.pose == .laptop ? FoldPose.laptop.spoken : FoldPose.open(landscape: false).spoken)
    }

    /// The whole screen in the laptop's upper half (Nov 1 2026, Sameer: "white bars on the top and
    /// the bottom … maximize that screen size as much as possible … without getting cut off"):
    /// the widest picture of the Mac's display, centred across with its foot on the fold, whose
    /// top corners stay clear of the screen's rounded ones. Nil for a window (it fills the half).
    /// From the room at rest: the keyboard never re-measures it.
    func wholeScreenSize(in room: CGSize) -> CGSize? {
        // (Fitted to the iPhone, the Mac's screen takes the half's shape as a window does.)
        guard watcher.isShowing, watcher.isDesktop, !watcher.fitsScreen, let size = watcher.videoSize ?? watcher.image?.size,
              size.width > 0, size.height > 0, room.width > 0, room.height > 0 else { return nil }
        let aspect = size.width / size.height
        // Edge to edge across (Nov 16 2026: in hand the half has no side margins); the top stays
        // clear of the screen's rounded corners (the status bar is hidden while a window is in hand).
        let w = min(room.width, (room.height - uprightPictureTop) * aspect).rounded(.down)
        return CGSize(width: w, height: (w / aspect).rounded(.down))
    }

    /// The band over the Mac's page in hand, between the screen's top edge and the picture: the
    /// Mac's own desktop under a light veil, as full screen draws it (`DuoFullScreen`) — a menu
    /// bar sits on it. `screen`: the size the wallpaper is laid out at, so it lines up.
    func macTopBand(width: CGFloat, height: CGFloat, screen: CGSize) -> some View {
        ZStack {
            DesktopBackground(wallpaper: AppModel.shared.wallpaper, settings: AppModel.shared.settings, glow: .clear)
            Color.black.opacity(0.22)
        }
        .frame(width: max(0, screen.width), height: max(0, screen.height))
        .frame(width: max(0, width), height: max(0, height), alignment: .top)
        .clipped()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    // MARK: The pieces

    /// The carousel — the page row, the Thread, the mic · keyboard · trackpad pages — as the phone
    /// builds it. `fill`: the room the pages take whole (the trackpad fills it, the mic sits in
    /// the middle of it); `rowHidden`: an inner deck (the laptop's, the side page's), where the modes are a row of their own
    /// (`DuoModeBar`), the Thread spans the half, the mic is a size up where there's room and the
    /// status line a size up — the Thread and the mic one group in the middle of the mode's room.
    func carousel(fill: CGFloat?, compact: Bool, rowHidden: Bool = false) -> some View {
        let deck = fill != nil
        // A flat inner screen's bottom bar is kept tight (the window has the room): the Thread's
        // slot a step slimmer and the status one line, as a deck's.
        // The laptop's deck: a size up where the mode has the room, the phone's mic and a slimmer
        // Thread where it hasn't (flat upright, a question's answers up) — never cut at the foot.
        let (micSize, slot) = rowHidden ? DuoLook.deckMicFit(fill ?? .infinity) : (CGFloat(92), deck ? 48 : compact ? 48 : 84)
        let micGroup = DuoLook.micGroup(micSize)
        // The Thread and the mic one group in the middle of the mode's room.
        let threadTop: CGFloat = rowHidden ? max(DuoLook.deckThreadTop, ((fill ?? 0) - slot - micGroup) / 2) : 0
        let oneLine = deck || compact
        return InputCarousel(input: input, watcher: watcher, compact: compact, threadHeight: slot + threadTop, fill: fill, rowHidden: rowHidden) {
            VStack(spacing: 0) {
                Color.clear.frame(height: deck ? 8 : compact ? 4 : 30)
                // The one mic sits here while the mic mode is up (`innerMic`) — on a deck its slot
                // is laid over the carousel at this place (below), so it never rides the Thread's
                // slot opening as the mic mode comes (the mic showed at the room's top and slid down).
                if rowHidden {
                    Color.clear.frame(width: micSize * 1.3, height: micSize * 1.25)
                } else {
                    micSlot(size: micSize, inHand: true, visible: input.page == .mic && !input.keysUp)
                }
                if oneLine {
                    FixedSlot(alignment: .top) {
                        Text("A").font(rowHidden ? .body : .subheadline).frame(maxWidth: .infinity)
                    } content: {
                        StatusLine(recorder: recorder, holding: holding || look == "holding", font: rowHidden ? .body : .subheadline, legible: true)
                    }
                    .dynamicTypeSize(...DynamicTypeSize.accessibility3)
                    .padding(.bottom, deck ? 2 : 6)
                } else {
                    statusSlot
                        .padding(.bottom, compact ? 6 : 18)
                }
            }
        } thread: {
            VStack(spacing: 0) {
                if threadTop > 0 { Color.clear.frame(height: threadTop) }
                ZStack {
                    Filament(mode: filamentMode, meter: recorder.meter, height: rowHidden ? slot * 1.25 : deck ? 56 : compact ? 56 : 96)
                        .frame(height: slot)
                    DeliveredCheck(visible: showCheck, color: checkColor)
                    timer.frame(maxHeight: .infinity, alignment: .bottom)
                }
                .frame(height: slot)
                // A deck's mode changed: the Thread goes with the mic page, at once, so the lit
                // mode and the room agree (its slot folds on the carousel's own spring after).
                .opacity(rowHidden && input.page != .mic ? 0 : 1)
                .animation(rowHidden ? (input.page == .mic ? Motion.pick(Motion.settle, reduce: reduceMotion) : Motion.leave) : nil, value: input.page)
            }
            .frame(height: slot + threadTop)
            .padding(.horizontal, -4)
        }
        .overlay(alignment: .top) {
            // Where the mic page puts the mic once the Thread's slot is open: the deck's mode room
            // has a set height, so this place is set too.
            if rowHidden {
                micSlot(size: micSize, inHand: true, visible: input.page == .mic && !input.keysUp)
                    .padding(.top, threadTop + slot + 8)
            }
        }
        .onChange(of: showLiveWords) { _, live in input.micOpen(live) }
    }
}

// MARK: Built ahead, shown by a fade (Nov 4 2026)

/// One of `keptPair`'s two, hidden or not.
struct KeptHidden: ViewModifier {
    var hidden: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.threadPaused) private var paused
    /// The size it had when last on screen: hidden, it keeps it. Laid out again in a room that
    /// changed meanwhile (the deck shorter with a window in hand, the status bar gone), the cover's
    /// view kept the scroll position that room gave it — its top bar came back cut in half — and
    /// fading out it re-laid itself into the deck (Send to dropped before the window moved).
    @State private var size: CGSize?

    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: CGSize.self) { $0.size } action: { if !hidden { size = $0 } }
            .frame(width: hidden ? size?.width : nil, height: hidden ? size?.height : nil, alignment: .top)
            // (Never more than the room, whatever it keeps: the one on screen stays where it is.)
            .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity, alignment: .top)
            .animation(hidden ? Motion.leave : Motion.pick(Motion.settle, reduce: reduceMotion)) { $0.opacity(hidden ? 0 : 1) }
            .allowsHitTesting(!hidden)
            .accessibilityGone(hidden)
            .environment(\.threadPaused, hidden || paused)
    }
}

extension EnvironmentValues {
    /// The inner screen's layout lies under full screen: built, hidden, its windows without viewers.
    @Entry var innerAsleep = false
}

// MARK: The inner screen's one mic (Nov 4 2026)

// The inner screen's layouts each have a mic in a different place — the cover's view (92 pt, under
// the Thread), the laptop's mic mode (112), the column beside a window (72) — and as one layout gave
// way to another the two mics faded through each other for a moment. Now each layout keeps only a
// slot (`micSlot`) and one mic, drawn over the whole inner screen (`innerMic`), goes to the slot
// of the layout on screen: it glides there and takes its size, and is never two. Being one view it
// also keeps a hold across a layout change.

/// Where a layout wants the mic: its frame, its size, whose it is and whether it shows.
struct MicSlot {
    var anchor: Anchor<CGRect>
    var size: CGFloat
    /// The layout it belongs to (`MainView.micOwner`): a layout on its way out still reports its
    /// slot for the length of its fade, and is ignored.
    var owner: String
    var visible: Bool
}

struct MicSlotKey: PreferenceKey {
    static let defaultValue: [MicSlot] = []
    static func reduce(value: inout [MicSlot], nextValue: () -> [MicSlot]) { value += nextValue() }
}

extension MainView {
    /// The size the one mic is drawn at, scaled to each slot (down, so it stays crisp).
    static let innerMicBase: CGFloat = DuoLook.deckMic

    /// Whose slot the mic goes to: the pose's layout (upright or on its side — folded or flat
    /// it's one layout), in hand or at rest.
    func micOwner(inHand: Bool) -> String {
        "\(posture.pose.foldAcross ? "upright" : "side")/\(inHand ? "hand" : "rest")"
    }

    /// A layout's place for the mic: the mic button's own frame, empty.
    func micSlot(size: CGFloat, inHand: Bool, visible: Bool = true) -> some View {
        let owner = micOwner(inHand: inHand)
        return Color.clear
            .frame(width: size * 1.3, height: size * 1.25)
            .anchorPreference(key: MicSlotKey.self, value: .bounds) { [MicSlot(anchor: $0, size: size, owner: owner, visible: visible)] }
            .accessibilityHidden(true)
    }

    /// The cover's view and the deck, both built, the one not on screen hidden (Nov 4 2026): Show
    /// it here and Done only fade between them — building the deck (its keyboard field, the
    /// trackpad, the keys) and the cover's view again each time held the main thread for a tenth
    /// of a second or more before anything moved. What leaves goes at once, what arrives fades in
    /// on the spring carrying the change (as `.handoff`); the hidden one takes no touch, says
    /// nothing to VoiceOver and its Thread stands still.
    func keptPair<Rest: View, Hand: View>(inHand: Bool, rest: Rest, hand: Hand) -> some View {
        // Both from the top: one that wants more room than there is (the laptop's modes, hidden
        // with a question up) must never push the other off centre — the cover's view lost its
        // top bar above the deck's edge that way.
        ZStack(alignment: .top) {
            rest.modifier(KeptHidden(hidden: inHand))
            hand.modifier(KeptHidden(hidden: !inHand))
        }
    }

    /// The one mic, over the inner screen's layouts, at the slot of the one on screen.
    func innerMic(_ slots: [MicSlot]) -> some View { InnerMic(main: self, slots: slots) }
}

/// The inner screen's one mic (`MainView.innerMic`).
///
/// It only ever shows in a slot that has settled (Nov 7 2026). A slot's frame is measured
/// mid-change — the keyboard's room collapsing in two passes, a layout handing over, the screen
/// turning — and the mic used to turn up at the first frame it was given and glide from there: on
/// the Mac window's text, over the Dock, over the glance, cut off in a corner. Now a frame counts
/// once it has held still for two display frames with nothing on its way (no pose change in the
/// last `poseQuiet`, the keyboard not coming or going, its own room not moving); from hidden the
/// mic fades in there; it glides only from a settled slot it showed in to another of the same
/// layout in the same pose; a pose change, or the window coming into hand or going back, hides it
/// until the new slot settles. A finger on it keeps it where it is, shown — a hold is never lost.
struct InnerMic: View {
    let main: MainView
    let slots: [MicSlot]

    /// Where it's drawn, at what size, in which pose — set only from a settled slot.
    @State private var placed: CGRect = .zero
    @State private var placedSize: CGFloat = 92
    @State private var placedPose: FoldPose?
    /// Whose slot it was placed in (`MainView.micOwner`): in hand or at rest.
    @State private var placedOwner: String?
    @State private var shown = false
    @State private var clock = SettleClock()
    @State private var settleTask: Task<Void, Never>?

    static let poseQuiet: TimeInterval = 0.45
    static let keyboardQuiet: TimeInterval = 0.35
    /// How long a shown mic moves in step with its slot after its room was re-laid (a spring's length).
    static let follow: TimeInterval = 0.9
    /// The longest it waits for a bar at the foot that's due, and the room that says it's there
    /// (the home indicator's 34 and the bar's 48 on the simulator; the threshold sits between).
    static let barWait: TimeInterval = 1.5
    static let roomQuiet: TimeInterval = 0.3
    static let footBarRoom: CGFloat = 60
    /// A few display frames: a spring's frames come further apart than two when the main thread
    /// is busy (a window coming into hand), and the mic took a frame mid-spring for its place.
    static let still: TimeInterval = 0.1

    /// What the slot says now and when anything last moved — a box, so the settling task reads
    /// the newest without the view redrawing for it.
    final class SettleClock {
        var target: Target?
        var rectChanged = Date.distantPast
        var quietUntil = Date.distantPast
        /// Until when a shown mic moves with its slot frame by frame: its room is being re-laid
        /// under it (a bar arriving late), and the layout it sits in springs to its new place.
        var followUntil = Date.distantPast
        /// Its room as last measured, and until when it waits for a bar at the foot that's due.
        var room: RoomKey?
        var barWaitUntil = Date.distantPast
    }

    /// The mic's own room: where it is on the screen and what it keeps clear of.
    struct RoomKey: Equatable {
        var frame: CGRect
        var insets: EdgeInsets
    }

    struct Target: Equatable {
        var rect: CGRect
        var size: CGFloat
        var pose: FoldPose
        var owner: String
        var visible: Bool
    }

    private var fingerDown: Bool { main.holding || main.stopOnRelease }

    var body: some View {
        GeometryReader { geo in
            let want = main.micOwner(inHand: main.watcher.isShowing)
            let slot = slots.last { $0.owner == want }
            let pose = main.posture.pose
            let r = slot.map { geo[$0.anchor] } ?? .zero
            // A slot laid out off the screen (a layout measured mid-turn) is no place for it.
            let onScreen = r.width > 1 && r.height > 1 && r.minX > -8 && r.minY > -8
            let target = Target(rect: r, size: slot?.size ?? 92, pose: pose, owner: want,
                                visible: (slot?.visible ?? false) && onScreen)
            // Never in a pose or a layout it wasn't placed in, not for a frame (unless a finger is
            // on it): the window coming into hand re-lays the screen in the very next passes.
            let visible = shown && ((placedPose == pose && placedOwner == want) || fingerDown)
            main.micCore(size: MainView.innerMicBase)
                .scaleEffect(placedSize / MainView.innerMicBase)
                .frame(width: placedSize * 1.3, height: placedSize * 1.25)
                // At rest the cover's view has the slot under its mic (`LandedSlot`); in hand
                // the deck has none, so the pill floats over the mic there.
                .landedPill(on: want.hasSuffix("/hand"), size: placedSize, namespace: main.micSpace)
                .opacity(visible ? 1 : 0)
                .animation(nil, value: pose)
                .position(x: placed.midX, y: placed.midY)
                .allowsHitTesting(visible)
                .accessibilityHidden(!visible)
                .onChange(of: target, initial: true) { old, new in heard(new, was: old) }
                .onChange(of: main.posture.settleSeq) { _, _ in poseMoved() }
                .onChange(of: main.input.keysUp) { _, _ in quiet(for: Self.keyboardQuiet) }
                // In hand or back at rest: the status bar, the bars and the kept layers re-lay the
                // screen over the next few passes (the system's, not ours) — gone at once, back
                // once that has settled. Gliding from the old slot, it rose or fell 50–100 pt
                // after Done and Show it here (Nov 7 2026, on his Duo: "the mic button seems to
                // shift up and then come down to its appropriate place after about a second").
                .onChange(of: main.watcher.isShowing) { _, _ in
                    quiet(for: Self.poseQuiet)
                    clock.barWaitUntil = Date().addingTimeInterval(Self.barWait)
                    // (At once: a fade began under a main thread busy building the window's
                    // half and drew its first frame after the room had moved — 82 pt up, opaque.)
                    if !fingerDown { hide(animated: false) }
                    settle()
                }
                // Its own room re-laid (a bar arriving late, the status bar's room given back):
                // whatever the slot says isn't settled yet.
                // Shown, it moves with the layout around it, in step — never after it, as a glide.
                .onChange(of: RoomKey(frame: geo.frame(in: .global), insets: geo.safeAreaInsets), initial: true) { _, room in
                    clock.room = room
                    clock.rectChanged = Date()
                    // (The layout follows its room a pass or two later — the fold's halves are
                    // measured and published after it — and only then springs: give it that.)
                    quiet(for: Self.roomQuiet)
                    if shown { clock.followUntil = Date().addingTimeInterval(Self.follow) }
                    if !shown { settle() }
                }
                .onAppear { clock.barWaitUntil = Date().addingTimeInterval(Self.barWait) }
                .onDisappear { settleTask?.cancel(); settleTask = nil }
        }
    }

    private func quiet(for seconds: TimeInterval) {
        clock.quietUntil = max(clock.quietUntil, Date().addingTimeInterval(seconds))
    }

    private func poseMoved() {
        quiet(for: Self.poseQuiet)
        clock.barWaitUntil = Date().addingTimeInterval(Self.barWait)
        if !fingerDown { hide(animated: false) }
        settle()
    }

    private func heard(_ new: Target, was old: Target) {
        if new.rect != old.rect || clock.target == nil { clock.rectChanged = Date() }
        if new.pose != old.pose { quiet(for: Self.poseQuiet); if !fingerDown { hide(animated: false) } }
        clock.target = new
        guard new.visible else {
            settleTask?.cancel(); settleTask = nil
            if !fingerDown { hide(animated: true) }
            return
        }
        // A finger on it: it stays in hand and follows its slot, as before.
        if fingerDown, shown {
            withAnimation(Motion.pick(Motion.settle, reduce: main.reduceMotion)) { place(new) }
            return
        }
        if shown, new.rect == placed, new.size == placedSize, new.pose == placedPose, new.owner == placedOwner { return }
        // Its room re-laid a moment ago: the slot is riding the layout's own spring — in step.
        if shown, new.pose == placedPose, new.owner == placedOwner, Date() < clock.followUntil {
            var t = Transaction(animation: nil); t.disablesAnimations = true
            withTransaction(t) { place(new) }
            return
        }
        settle()
    }

    private func hide(animated: Bool) {
        guard shown else { return }
        if animated { withAnimation(.easeOut(duration: 0.1)) { shown = false } } else {
            var t = Transaction(animation: nil); t.disablesAnimations = true
            withTransaction(t) { shown = false }
        }
    }

    private func place(_ t: Target) {
        placed = t.rect
        placedSize = t.size
        placedPose = t.pose
        placedOwner = t.owner
    }

    /// Waits for the slot to hold still with nothing on its way, then shows the mic there.
    private func settle() {
        settleTask?.cancel()
        let began = Date()
        settleTask = Task { @MainActor in
            while !Task.isCancelled {
                guard let t = clock.target, t.visible else { return }
                let now = Date()
                // The keyboard page's keyboard still up after the page left it: on its way down
                // (for a moment at most — a keyboard that stays isn't one going).
                if main.input.keysUp, main.input.page != .keyboard, now.timeIntervalSince(began) < 0.6 { quiet(for: 0.05) }
                // Upright at rest the system puts the bar's lower group at the foot — after a turn,
                // most of a second late (the stack still laying out the vertical bar it had); the
                // mic's slot then rises by the bar's height while all above it stays (Nov 7 2026,
                // his Duo: "the mic button seems to shift … then come down to its appropriate
                // place"). Due and not there yet: not settled (for `barWait` at most — if it never
                // comes, the mic still shows).
                if main.uprightFootBar, (clock.room?.insets.bottom ?? 0) < Self.footBarRoom, now < clock.barWaitUntil { quiet(for: 0.05) }
                let ready = max(clock.rectChanged.addingTimeInterval(Self.still), clock.quietUntil)
                if ready > now {
                    try? await Task.sleep(nanoseconds: UInt64(ready.timeIntervalSince(now) * 1e9) + 2_000_000)
                    continue
                }
                commit(t)
                return
            }
        }
    }

    private func commit(_ t: Target) {
        settleTask = nil
        if shown, placedPose == t.pose, placedOwner == t.owner, placed.width > 1 {
            withAnimation(Motion.pick(Motion.settle, reduce: main.reduceMotion)) { place(t) }
            return
        }
        var still = Transaction(animation: nil); still.disablesAnimations = true
        withTransaction(still) { shown = false; place(t) }
        // Placed first, then faded in there (a frame later, so the move is never part of the fade).
        Task { @MainActor in
            guard clock.target == t else { return }
            withAnimation(main.reduceMotion ? .easeInOut(duration: 0.15) : .easeOut(duration: 0.15)) { shown = true }
        }
    }
}

/// Full screen (Nov 3 2026, Sameer: "the window take up the entirety, edge to edge, of the full
/// screen"): the inner screen on its side is the Mac's screen and nothing else — no deck, no bar,
/// no status bar. The window has the screen's shape (`Watcher.setFullScreen`); the whole screen
/// fills it. Taps, drags, pinches and scrolls go to the Mac as in the window view. Beside the
/// floating mic: the way out on its left and a trackpad toggle on its right, always shown (Nov 7
/// 2026, Sameer: "the zoom out toggle next to the mic was there permanently … so that users don't
/// struggle to figure out how to close the screen"). A press and hold anywhere brings a see-through
/// trackpad up under the finger (Nov 3 2026, Sameer: "a see through track pad should appear there
/// quickly and stay for a few seconds … dissolve away after like 5 sec of no interaction"); the
/// toggle brings the same pad up over the mic.
struct DuoFullScreen: View {
    let main: MainView
    @ObservedObject private var watcher: Watcher
    @ObservedObject private var input: MacInput
    /// Where the pad was called up (in this view), while it's up.
    @State private var padAt: CGPoint?
    @State private var padTask: Task<Void, Never>?
    /// When the pad was last used — a box, so a finger moving on it doesn't redraw the view.
    @State private var padClock = PadClock()
    #if DEBUG
    @State private var padFromButton = false
    #endif
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(main: MainView) {
        self.main = main
        _watcher = ObservedObject(wrappedValue: main.watcher)
        _input = ObservedObject(wrappedValue: main.watcher.input)
    }

    final class PadClock { var last = Date(); var holding = false }
    static let padSize = CGSize(width: 340, height: 220)
    /// How long the pad stays with nothing on it (Sameer: "5 sec … is too long. Make it 3 sec").
    static let padHold: TimeInterval = 3

    var body: some View {
        GeometryReader { geo in
            let top = main.fittedTop
            WatchWindow(watcher: watcher, interactive: true, bezelWidth: 0, corner: 0, fill: true,
                        onHold: { summonPad(at: CGPoint(x: $0.x, y: $0.y + top)) },
                        // The finger that held is already a trackpad finger: no lifting first.
                        onHoldMoved: { [padClock] d, dt in padClock.last = Date(); input.pointerMoved(by: d, dt: dt) },
                        onHoldEnded: { [padClock] in padClock.last = Date(); padClock.holding = false })
                // The fitted Whole Screen (Nov 16 2026): the Mac's screen from under the island (or
                // just clear of the rounded corners) to the screen's sides and foot — the band
                // over it is the Mac's own desktop, as its menu bar sits on it.
                .frame(width: geo.size.width, height: max(0, geo.size.height - top))
                .frame(width: geo.size.width, height: geo.size.height, alignment: .bottom)
                .background(alignment: .top) {
                    if top > 0 {
                        ZStack {
                            DesktopBackground(wallpaper: AppModel.shared.wallpaper, settings: AppModel.shared.settings, glow: .clear)
                            Color.black.opacity(0.22)
                        }
                        .frame(width: geo.size.width, height: geo.size.height)
                        .frame(height: top, alignment: .top)
                        .clipped()
                        .accessibilityHidden(true)
                    }
                }
                .overlay(alignment: .bottom) { MacPermissionBanner(watcher: watcher) }
                .overlay(alignment: .bottom) {
                    if main.showLiveWords {
                        DuoLiveWords(main: main, room: geo.size)
                            .transition(.opacity.combined(with: .move(edge: .bottom)))
                    }
                }
                .overlay {
                    if let at = padAt { pad(at: at, in: geo.size) }
                }
                // The mic, small, wherever he left it (never faded: it's the app's point) — the way
                // out on its left and the trackpad on its right, never faded either (Nov 7 2026). In
                // the screen's top-left corner the way out sat over the Mac window's own close,
                // minimise and zoom buttons (Nov 4 2026); beside the mic it's where he put the mic —
                // somewhere he doesn't need on the Mac — and under his thumb.
                .overlay {
                    FloatingMic(main: main, room: geo.size) { exitButton } trackpad: { disc in
                        if input.pages.contains(.trackpad) { trackpadButton(disc: disc, room: geo.size) }
                    }
                }
        }
        .ignoresSafeArea()
        // The ground where the picture doesn't reach — on a tall screen, until the Mac's reshaped
        // picture lands — is the Mac's own desktop under a dark veil, not black (Nov 8 2026, round
        // 3: the old wide picture over the top 60% of a black screen read as a feed on a TV).
        .background {
            ZStack {
                DesktopBackground(wallpaper: AppModel.shared.wallpaper, settings: AppModel.shared.settings, glow: .clear)
                Color.black.opacity(0.62)
            }
            .ignoresSafeArea()
        }
        .onAppear {
            #if DEBUG
            // MACROPHONE_FULLSCREEN_PAD=x,y: the hold's pad at that point, 2 s in (for a screenshot).
            if let v = DebugHooks.env["MACROPHONE_FULLSCREEN_PAD"]?.split(separator: ",").compactMap({ Double($0) }), v.count == 2 {
                Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 2_000_000_000)
                    _ = summonPad(at: CGPoint(x: v[0], y: v[1]))
                    padClock.holding = false
                }
            }
            // MACROPHONE_FULLSCREEN_TRACKPAD=1: the trackpad button's pad, 2 s in (for a screenshot).
            if DebugHooks.env["MACROPHONE_FULLSCREEN_TRACKPAD"] == "1" {
                Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 2_000_000_000)
                    padFromButton = true
                }
            }
            #endif
        }
        .onDisappear { padTask?.cancel(); padTask = nil }
        // The page left the trackpad (the mic opened): the pad goes with it.
        .onChange(of: input.page) { _, p in if p != .trackpad, padAt != nil { dismissPad() } }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Your Mac, full screen")
    }

    // MARK: The trackpad on a hold

    /// A hold on the picture: the pad comes up centred under the finger (kept on screen) and the
    /// pointer shows — instead of a right-click (two fingers still right-click).
    private func summonPad(at p: CGPoint) -> Bool { summonPad(at: p, held: true) }

    /// `held`: the finger that called it is still down (a hold) — the button's tap isn't.
    private func summonPad(at p: CGPoint, held: Bool) -> Bool {
        guard input.pages.contains(.trackpad), !main.showLiveWords else { return false }
        Haptics.grab()
        padClock.last = Date()
        padClock.holding = held
        withAnimation(reduceMotion ? .easeOut(duration: 0.15) : .spring(response: 0.2, dampingFraction: 0.85)) { padAt = p }
        input.show(.trackpad, quiet: true)
        armPad()
        return true
    }

    /// Dissolves the pad once nothing has touched it for `padHold` seconds.
    private func armPad() {
        padTask?.cancel()
        padTask = Task { @MainActor in
            while !Task.isCancelled {
                // A finger still down on it, even at rest, is using it.
                if padClock.holding { padClock.last = Date() }
                let left = Self.padHold - Date().timeIntervalSince(padClock.last)
                if left <= 0 { dismissPad(); return }
                try? await Task.sleep(nanoseconds: UInt64(left * 1e9) + 50_000_000)
            }
        }
    }

    private func dismissPad() {
        padTask?.cancel()
        padTask = nil
        withAnimation(.easeOut(duration: reduceMotion ? 0.2 : 0.6)) { padAt = nil }
        if input.page == .trackpad { input.show(.mic, quiet: true) }
    }

    private func pad(at p: CGPoint, in room: CGSize) -> some View {
        let size = Self.padSize
        let inset = DuoLook.edgeInset
        let x = min(max(p.x, inset + size.width / 2), max(inset + size.width / 2, room.width - inset - size.width / 2))
        let y = min(max(p.y, inset + size.height / 2), max(inset + size.height / 2, room.height - inset - size.height / 2))
        let shape = RoundedRectangle(cornerRadius: WatchLook.bezel, style: .continuous)
        return TrackpadSurface(input: input, watcher: watcher, onUse: { [padClock] in padClock.last = Date() })
            // See-through: the window shows under a light frost and a hairline edge.
            .background(.ultraThinMaterial.opacity(0.5), in: shape)
            .background(Color.white.opacity(0.06), in: shape)
            .overlay(shape.strokeBorder(Color.white.opacity(0.4), lineWidth: 1).allowsHitTesting(false))
            .clipShape(shape)
            .shadow(color: .black.opacity(0.25), radius: 12, y: 4)
            .frame(width: size.width, height: size.height)
            .position(x: x, y: y)
            .transition(.asymmetric(insertion: .opacity.combined(with: .scale(scale: 0.92)), removal: .opacity))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Trackpad")
            .accessibilityHint("Moves the pointer on your Mac. It goes away after a few seconds unused.")
            .accessibilityIdentifier("fullscreen-trackpad")
    }

    private typealias Mic = FloatingMic<EmptyView, EmptyView>

    /// The trackpad toggle on the mic's right (Nov 7 2026, Sameer: "a trackpad button to the right
    /// of the mic button to temp transform the mic into a track pad"): the hold's pad, over the mic
    /// (under it when there's no room above), lit while it's up; a tap again puts it away, and it
    /// dissolves after the same 3 s unused.
    private func trackpadButton(disc: CGPoint, room: CGSize) -> some View {
        let on = padAt != nil
        return Button {
            if on { dismissPad() } else { _ = summonPad(at: Self.padSpot(disc: disc, room: room), held: false) }
        } label: {
            Image(systemName: "rectangle.and.hand.point.up.left")
                .font(.subheadline.weight(.semibold))
        }
        .buttonStyle(WatchCellStyle(width: Mic.exitSize, height: Mic.exitSize, tint: on ? Ink.onTint : Ink.ink))
        // Lit while the pad is up: white on the accent, over the glass (as Paste & Send).
        .background(Circle().fill(Light.cyan).opacity(on ? 1 : 0))
        .watchGlass(Circle())
        .animation(.easeOut(duration: 0.2), value: on)
        .disabled(main.showLiveWords)
        .accessibilityLabel("Trackpad")
        .accessibilityValue(on ? "On" : "Off")
        .accessibilityAddTraits(.isToggle)
        .accessibilityIdentifier("watch-fullscreen-trackpad")
        #if DEBUG
        .onChange(of: padFromButton) { _, go in
            guard go else { return }
            padFromButton = false
            if padAt == nil { _ = summonPad(at: Self.padSpot(disc: disc, room: room), held: false) }
        }
        #endif
    }

    /// The button's pad: centred over the mic, clear of its lip and the Undo chip above it (under
    /// the disc when the screen has no room above); `pad(at:in:)` keeps it on screen.
    static func padSpot(disc: CGPoint, room: CGSize) -> CGPoint {
        let h = padSize.height, inset = DuoLook.edgeInset
        let above = disc.y - Mic.size / 2 - 32 - 30 - h / 2
        if above - h / 2 >= inset { return CGPoint(x: disc.x, y: above) }
        return CGPoint(x: disc.x, y: disc.y + Mic.size * 0.65 + 10 + h / 2)
    }

    private var exitButton: some View {
        Button {
            watcher.setFullScreen(false)
        } label: {
            Image(systemName: "arrow.down.forward.and.arrow.up.backward")
                .font(.subheadline.weight(.semibold))
        }
        .buttonStyle(WatchCellStyle(width: Mic.exitSize, height: Mic.exitSize))
        .watchGlass(Circle())
        .accessibilityLabel("Exit Full Screen")
        .accessibilityIdentifier("watch-fullscreen-exit")
    }
}

/// The mic in full screen (Nov 3 2026, Sameer: "make it small and give me a little lip on it so I
/// could drag and move anywhere"): the same mic button, small, with a grab tab on its top edge.
/// The disc keeps its tap and hold (a dictation); only the lip moves it, so a hold is never taken
/// for a drag. It stays where it's left (a fraction of the screen, `duo.fullscreen.mic`), kept clear
/// of the screen's rounded corners. The way out on the disc's left and the trackpad on its right go
/// with it, level with the disc; the three are kept on screen together.
struct FloatingMic<Exit: View, Trackpad: View>: View {
    let main: MainView
    var room: CGSize
    /// The way out of full screen, left of the disc (always shown, but while the lip is dragged).
    @ViewBuilder var exit: () -> Exit
    /// The trackpad toggle, right of the disc; given the disc's centre (where its pad goes).
    @ViewBuilder var trackpad: (CGPoint) -> Trackpad
    // First at the right edge, low (Nov 8 2026 — 0.72: under the laptop's fold, which halfway
    // down sat exactly on; above a chat's Send button, which bottom-right sat on, Nov 7 2026).
    @AppStorage("duo.fullscreen.mic.x") private var fx = 1.0
    @AppStorage("duo.fullscreen.mic.y") private var fy = 0.72
    @State private var drag: CGSize = .zero
    @State private var dragging = false
    /// Idle (Nov 8 2026, the review: "permanently over content"): after 3 s untouched the trio
    /// dims — the way out stays visible, as Sameer asked, but quiet — and any touch of it, or
    /// the mic opening, brings it back.
    @State private var idle = false
    @State private var idleTask: Task<Void, Never>?
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    static var size: CGFloat { 52 }
    /// The lip above the disc, and how far it overlaps it.
    static var lip: CGSize { CGSize(width: 34, height: 16) }
    /// The exit button beside the disc.
    static var exitSize: CGFloat { 40 }
    /// From the disc's centre to a button's.
    static var gap: CGFloat { size * 0.65 + 6 + exitSize / 2 }

    var body: some View {
        let centre = place(CGPoint(x: home.x + drag.width, y: home.y + drag.height))
        // The buttons level with the disc (the lip's frame is above it: 32 pt, less the 7 they
        // overlap): the way out on the left, the trackpad on the right — always that way round, so
        // they're where he last saw them; `place` keeps all three on screen.
        let disc = CGPoint(x: centre.x, y: centre.y + (32 - 7) / 2)
        let gap = Self.gap
        ZStack {
            // The lip just above the disc's ring, a few points clear of it (the lip's frame carries
            // 8 pt of touch room under it; the button's runs a little past the ring).
            VStack(spacing: -7) {
                lip.zIndex(1)
                main.floatingMicButton(size: Self.size)
            }
            .scaleEffect(dragging ? 1.06 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.8), value: dragging)
            .position(centre)
            // Undo, while the Mac can take the paste back: just above the lip, with the mic
            // wherever he left it — the exit sits beside the disc, so the two never meet.
            if !dragging {
                UndoChip()
                    .position(x: centre.x, y: max(centre.y - 37 - 8 - 14, 22))
            }
            if !dragging {
                exit()
                    .position(x: disc.x - gap, y: disc.y)
                    .transition(.opacity)
                // (While the mic is open its place is the mic's × — cancel.)
                if !main.isRecording {
                    trackpad(disc)
                        .position(x: disc.x + gap, y: disc.y)
                        .transition(.opacity)
                }
            }
        }
        .opacity(idle && !main.isRecording ? 0.45 : 1)
        .animation(.easeInOut(duration: 0.4), value: idle)
        // Any touch on the trio wakes it (the buttons' own taps still land).
        .simultaneousGesture(DragGesture(minimumDistance: 0).onChanged { _ in wake() }.onEnded { _ in wake() })
        .onAppear { rest() }
        .onChange(of: main.isRecording) { _, _ in wake() }
        .onDisappear { idleTask?.cancel() }
    }

    private func wake() {
        if idle { idle = false }
        rest()
    }

    private func rest() {
        idleTask?.cancel()
        idleTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            guard !Task.isCancelled else { return }
            idle = true
        }
    }

    private var lip: some View {
        Capsule()
            .fill(.ultraThinMaterial)
            .overlay(Capsule().strokeBorder(Ink.line, lineWidth: 0.5))
            .overlay(Capsule().fill(Ink.secondary).frame(width: 14, height: 3))
            .frame(width: Self.lip.width, height: Self.lip.height)
            .shadow(color: .black.opacity(reduceTransparency ? 0 : 0.18), radius: 3, y: 1)
            // A thumb's worth of target round the little tab.
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 2, coordinateSpace: .global)
                .onChanged { v in
                    if !dragging { dragging = true; Haptics.grab() }
                    drag = v.translation
                }
                .onEnded { v in
                    let p = place(CGPoint(x: home.x + v.translation.width, y: home.y + v.translation.height))
                    if room.width > 0, room.height > 0 { fx = p.x / room.width; fy = p.y / room.height }
                    drag = .zero
                    dragging = false
                    Haptics.arrived()
                })
            .accessibilityHidden(true)
    }

    /// Where it rests (kept on screen: a drag moves it from there at once, even from the edge).
    private var home: CGPoint { place(CGPoint(x: fx * room.width, y: fy * room.height)) }

    /// The centre kept so the whole of it — the buttons either side too — is on screen and out of
    /// the rounded corners.
    private func place(_ p: CGPoint) -> CGPoint {
        let inset = DuoLook.edgeInset
        let halfW = max(Self.size * 0.8, Self.gap + Self.exitSize / 2), top = Self.size / 2 + Self.lip.height + 8, bottom = Self.size * 0.8
        return CGPoint(x: min(max(p.x, inset + halfW), room.width - inset - halfW),
                       y: min(max(p.y, inset + top), room.height - inset - bottom))
    }
}

/// The window in hand and the glance each give up their viewer only once they've faded out (a
/// viewer gone at once left an empty plate fading where the picture had been); the one arriving
/// has its viewer at once.
struct DormantAfterFade: ViewModifier {
    var inHand: Bool
    @Binding var panel: Bool
    @Binding var glance: Bool
    @State private var task: Task<Void, Never>?

    func body(content: Content) -> some View {
        content
            .onChange(of: inHand) { _, on in
                task?.cancel()
                if on { panel = false } else { glance = false }
                task = Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 250_000_000)
                    guard !Task.isCancelled else { return }
                    if on { glance = true } else { panel = true }
                }
            }
    }
}

/// The Mac's half of a folded screen — a MacBook's screen: the picture filling the half, nothing
/// laid over it (on the book's page the name is a row above it and the answers a row under it);
/// the words you're saying over the picture while the mic is open. Or the glance.
struct DuoMacHalf: View {
    let main: MainView
    /// The book's page: narrow and tall, so the header takes two rows.
    var vertical: Bool
    /// The half's size (what the words over the picture may take).
    var room: CGSize
    /// The laptop's screen (Nov 1 2026): no bezel, no corner — the picture is the half.
    var edge = false
    @ObservedObject private var watcher: Watcher
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(main: MainView, vertical: Bool, room: CGSize, edge: Bool = false) {
        self.main = main
        self.vertical = vertical
        self.room = room
        self.edge = edge
        _watcher = ObservedObject(wrappedValue: main.watcher)
        _handDormant = State(initialValue: !main.watcher.isShowing)
        _glanceDormant = State(initialValue: main.watcher.isShowing)
    }

    private var bezel: CGFloat { edge ? 0 : DuoLook.halfBezel }
    private var corner: CGFloat { edge ? DuoLook.edgeCorner : DuoLook.halfCorner }

    var body: some View {
        // The window in hand and the glance, both built, one hidden (Nov 4 2026): Show it here
        // and Done only fade between them; only the one on screen has a viewer.
        let inHand = watcher.isShowing
        ZStack {
            handScreen
                // The tests read the window's place off this (it must never move).
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("duo-window")
                .modifier(KeptHidden(hidden: !inHand))
            glanceScreen.modifier(KeptHidden(hidden: inHand))
        }
        .modifier(DormantAfterFade(inHand: inHand, panel: $handDormant, glance: $glanceDormant))
        .animation(Motion.pick(Motion.settle, reduce: reduceMotion), value: shortPicture != nil)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Your Mac")
    }

    @State private var handDormant: Bool
    @State private var glanceDormant: Bool
    @Environment(\.innerAsleep) private var asleep

    /// The window in hand.
    @ViewBuilder private var handScreen: some View {
        if !vertical {
            // The laptop (Oct 31 2026, Sameer: "the view window fully filling one half … the hot
            // keys to all be the bottom half … so that nothing blocks the view window"): the
            // picture is the whole half and nothing lies over it — the header, the answers and the
            // words you're saying are on the deck.
            screen(footInset: 0, floating: false)
        } else if let short = shortPicture {
            // A window that can't fill the half (the fourth pass — the Mac can't reshape it, or
            // hasn't yet: the whole screen, a window on the book's tall page): the picture at the
            // top at the scale that fills the width, and the room under it holds what floated over
            // it — the answers with Esc · Keys and Pan | Scroll (or the keys), the words you're
            // saying. No black above or below.
            // (Nov 16 2026: nothing under it — the answers are on the deck beside it, the words
            // you're saying over the deck's mic.)
            VStack(spacing: 0) {
                screen(footInset: 0, floating: false)
                    .frame(height: short)
                Spacer(minLength: 0)
            }
        } else {
            // The side page (Nov 16 2026): the picture alone, the whole page — its name heads
            // the right page (Nov 9 2026) and a question's answers are a row on that deck too.
            screen(footInset: 0, floating: true)
        }
    }

    /// The glance.
    private var glanceScreen: some View {
        DuoGlance(watcher: watcher, fill: true, edge: edge, dormant: glanceDormant || asleep)
    }

    /// The screen: the picture edge to edge, nothing over it but — `floating`, only while the mic
    /// is open — the words you're saying.
    private func screen(footInset: CGFloat, floating: Bool) -> some View {
        WatchWindow(watcher: watcher, interactive: true, bezelWidth: bezel, corner: corner, fill: true, footInset: footInset, dormant: handDormant || asleep)
            // Where the window in hand is on the screen: full screen's flight lands on it (Nov 8
            // 2026, round 3 — it had landed near full-screen size and re-laid to the page).
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { InnerWindowSpot.shared.frame = $0 }
            .overlay(alignment: .bottom) { MacPermissionBanner(watcher: watcher) }
        // (Nov 10 2026: the words you're saying are on the deck, over the mic, once — they had
        // also been laid over the window here, the same card twice on one screen.)
    }

    /// The picture's height when it can't fill the half — a window shaped nothing like it (one
    /// the Mac can't reshape, or hasn't yet; the whole screen) on the book's tall page: fitted
    /// across the page's width, the bezel round it (Nov 9 2026: fitted, never zoomed past the
    /// width). Nil when that fills the half, or when what's left under it would be too little.
    private var shortPicture: CGFloat? {
        // The laptop's screen is the picture, whatever its shape (fitted in the half).
        // Only a window the Mac can't reshape (the Whole Screen, an older Mac): one it can takes the
        // page's whole room — sized from its current picture, the page sent that picture's shape
        // back to the Mac and the window could never grow to fill it (Nov 9 2026: 438×282 on a
        // 438×480 page, every time).
        guard vertical, watcher.isDesktop ? !watcher.fitsScreen : !watcher.canFitToPhone,
              watcher.hasPicture, let size = watcher.videoSize ?? watcher.image?.size, size.width > 0, size.height > 0 else { return nil }
        let width = room.width - 2 * DuoLook.halfBezel
        let h = width * size.height / size.width + 2 * DuoLook.halfBezel
        // The header's rows above it, the answers and the keys under it.
        return h < room.height - 40 ? (h / 2).rounded() * 2 : nil
    }
}

/// The words you're saying, over the picture (a folded half): where they're going and the words
/// themselves on a card of glass over the foot of the screen, up to half the half.
struct DuoLiveWords: View {
    let main: MainView
    var room: CGSize
    /// Under a picture that doesn't fill the half, not over it: the card takes the room it has.
    var below = false

    var body: some View {
        VStack(spacing: 0) {
            DestinationLine(words: main.recorder.words)
                .padding(.horizontal, 18)
                .padding(.top, 14)
            LiveWords(words: main.recorder.words, listening: main.isRecording)
                .padding(.horizontal, 18)
                .padding(.top, 6)
                .padding(.bottom, 12)
                .frame(maxHeight: .infinity, alignment: .top)
                .clipped()
        }
        .frame(maxWidth: 640)
        .frame(height: below ? nil : max(120, min(room.height * 0.62, 320)))
        .frame(maxHeight: below ? 360 : nil)
        .watchGlass(RoundedRectangle(cornerRadius: WatchLook.card, style: .continuous))
        .padding(.horizontal, 12)
        .padding(.bottom, 12)
        .accessibilityElement(children: .contain)
    }
}

/// The inner screen's deck, on every pose (Nov 7 2026, round 3 — one control vocabulary): with a
/// window in hand, one mode at a time filling the deck — the trackpad edge to edge, the mic with
/// the Thread across it, or the iOS keyboard — picked by `DuoModeBar` at its foot. The laptop (and
/// flat upright) adds the window's header under the modes and a question's answers over them; the
/// side page (the book, flat on its side) heads the deck with the window's name and, while one is
/// up, a question's answers (Nov 16 2026: the left page is the picture alone) — its controls are
/// in the vertical bar. Nothing in hand: the cover's own
/// view, whole (Nov 1 2026: the half that was the cover goes on being the cover). `vertical`: the
/// side page.
struct DuoDeck: View {
    let main: MainView
    var vertical: Bool
    @ObservedObject private var watcher: Watcher
    @ObservedObject private var input: MacInput
    @EnvironmentObject private var model: AppModel

    init(main: MainView, vertical: Bool) {
        self.main = main
        self.vertical = vertical
        _watcher = ObservedObject(wrappedValue: main.watcher)
        _input = ObservedObject(wrappedValue: main.watcher.input)
    }

    var body: some View {
        // Both stay built (`keptPair`): Show it here and Done only fade between them.
        main.keptPair(inHand: watcher.isShowing, rest: main.phoneBody, hand: modes)
        .animation(Motion.pick(Motion.settle, reduce: main.reduceMotion), value: watcher.isShowing)
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(watcher.isShowing ? "The deck: trackpad, keyboard and mic" : "Send to and the mic")
    }

    /// The keyboard page is asked for or still up: what it covers gives way at once.
    private var keyboardAsked: Bool { input.page == .keyboard || input.keysUp }

    /// The deck's answers row (the laptop's, and the side page's since Nov 16 2026): a question up, and never while the keyboard is asked for or up —
    /// whenever it shows the keyboard is down, so its chips (Esc first) never change under the
    /// finger, and the keyboard's bar never slides up through them (Nov 7 2026).
    private var answersShown: Bool {
        watcher.phase.holdsLayout && !main.showLiveWords && watcher.answers != nil && !keyboardAsked
    }

    /// The deck in hand (Nov 1 2026, Sameer: "the trackpad is really small … I should still be
    /// able to select mic mode, keyboard mode to trackpad mode and have each of those modes take
    /// up the full half"; Nov 7 2026: the same on the side page, where a column of everything at
    /// once had made a 90° fold change the whole control model). The deck's height never changes
    /// with its mode or a question, so the window never moves. While you talk, the words sit over
    /// the Thread and the mic under them, lit to stop; the modes stay in their place, dimmed.
    private var modes: some View {
        VStack(spacing: 6) {
            if vertical {
                // On its side the window's name, its page dots and the paperclip head the right page
                // (Nov 9 2026, Sameer: "move these controls in landscape mode to the top of the right
                // screen so that there is more room on the left for the window"); the left page is
                // the window alone (its answers the next row here). The rest of its buttons are in the
                // vertical bar, as before.
                // (A regular iPhone on its side, and an iPad's column: too narrow for one row — on
                // an iPad the window's name was cut to a letter, Dec 5 2026.)
                WatchHeaderBar(watcher: watcher, twoRows: main.posture.phoneOnSide || Device.isPad, secondRowHidden: main.posture.phoneOnSide && keyboardAsked, dragSwitch: true) { t, _ in
                    watcher.say(t.title, symbol: "arrow.left.and.right")
                }
                // (An iPad has no vertical bar: the header holds every button, Full Screen too.)
                .environment(\.fullScreenAvailable, Device.isPad || main.posture.phoneOnSide)
                .padding(.horizontal, 12)
            }
            // (Held, dimmed, while the link comes back: the deck under them never moves for a blip.)
            if answersShown {
                WatchActions(watcher: watcher, floating: true, oneLine: true)
                    .padding(.horizontal, 12)
                    .watchLive(watcher.phase)
                    .transition(.asymmetric(insertion: .opacity.animation(Motion.pick(Motion.settle, reduce: main.reduceMotion)),
                                            removal: .opacity.animation(Motion.leave)))
            }
            GeometryReader { g in room(g.size) }
            modeRow
                .padding(.horizontal, 12)
                .padding(.bottom, !vertical && input.keysUp ? 8 : 0)
            // (Gone while the keyboard is up — Nov 9 2026, Sameer's flat-upright screenshot: the
            // deck ends at the keyboard's top, so the row was squeezed out under the modes with
            // its tops showing over the keyboard's bar. Done and the rest are back with hide.)
            if !vertical, !input.keysUp {
                // The window's controls at the deck's foot (Nov 1 2026, Sameer: "move all of the Mac
                // controls and … window selection tools to the bottom so that they don't
                // interfere"): the keyboard rises over them, and nothing sits between the window and
                // the deck.
                WatchHeaderBar(watcher: watcher, dragSwitch: true) { t, _ in
                    watcher.say(t.title, symbol: "arrow.left.and.right")
                }
                // Full Screen beside the name, upright (Nov 8 2026: the laptop and flat upright
                // have no vertical bar to hold it).
                .environment(\.fullScreenAvailable, true)
                .padding(.horizontal, 12)
                .padding(.bottom, 6)
            }
        }
        // The side page lines up with the window's page beside it (in from the screen's corners).
        .padding(.top, vertical ? DuoLook.edgeInset : 6)
        .padding(.bottom, vertical ? DuoLook.edgeInset : 0)
        .animation(Motion.pick(Motion.settle, reduce: main.reduceMotion), value: watcher.answers?.id)
        .animation(Motion.pick(Motion.settle, reduce: main.reduceMotion), value: main.showLiveWords)
        .animation(Motion.pick(Motion.settle, reduce: main.reduceMotion), value: answersShown)
    }

    /// The mode's room. The carousel stays in it whatever the mode (it holds the keyboard's field);
    /// with the keyboard up on the side page nothing of it shows, and only the modes stay, over the
    /// keyboard — Trackpad or Mic one tap away.
    private func room(_ size: CGSize) -> some View {
        let mic = DuoLook.deckMicFit(size.height).mic
        return main.carousel(fill: size.height, compact: true, rowHidden: true)
            .frame(width: size.width, height: size.height, alignment: .top)
            .overlay {
                // Keyboard lit, the keyboard not up yet: the room is already the keyboard's.
                if input.page == .keyboard, !input.keysUp {
                    VStack(spacing: 8) {
                        Image(systemName: MacInput.Page.keyboard.symbol).font(.system(size: 28, weight: .regular))
                        Text(MacInput.Page.keyboard.title).font(.subheadline.weight(.semibold))
                    }
                    .foregroundStyle(Ink.tertiary)
                    .accessibilityHidden(true)
                    .allowsHitTesting(false)
                    .transition(.asymmetric(insertion: .opacity.animation(.easeOut(duration: 0.2).delay(0.08)),
                                            removal: .opacity.animation(Motion.leave)))
                }
            }
            .overlay(alignment: .top) {
                if main.showLiveWords {
                    // The room above the mic, which sits in the middle of the mode's room with
                    // its Thread (`carousel`): the card ends over the disc, never under it.
                    let fit = DuoLook.deckMicFit(size.height)
                    let threadTop = max(DuoLook.deckThreadTop, (size.height - fit.slot - DuoLook.micGroup(fit.mic)) / 2)
                    DuoLiveWords(main: main, room: size, below: true)
                        .frame(height: max(72, threadTop + fit.slot + 6))
                        .allowsHitTesting(false)
                        .transition(.opacity)
                }
            }
    }

    /// The modes in the middle of their row, Open an App at its end (the way to an app that isn't
    /// open, with a window in hand: the window's name menu lists only the open ones).
    private var modeRow: some View {
        HStack(spacing: 8) {
            // Its twin's width on the other side, so the modes sit in the row's middle.
            Color.clear.frame(width: 44, height: 1)
            Spacer(minLength: 0)
            if input.pages.count > 1 {
                DuoModeBar(input: input)
                    .opacity(main.showLiveWords ? 0.4 : 1)
                    .allowsHitTesting(!main.showLiveWords)
            }
            Spacer(minLength: 0)
            Button { model.sheet = .openApp } label: {
                Image(systemName: "plus")
                    .font(.system(size: 17, weight: .semibold))
                    .frame(width: 44, height: 44)
                    .contentShape(Circle())
            }
            .buttonStyle(WatchCellStyle(width: 44, height: 44))
            .watchGlass(Circle())
            .disabled(!model.isConnected || main.showLiveWords)
            .accessibilityLabel("Open an App")
            .accessibilityHint("Opens an app on your Mac.")
            .accessibilityIdentifier("deck-open-app")
        }
        .frame(height: DuoModeBar.height)
    }
}

/// The glance (Oct 25 2026): the picked app's window, live and big, with its controls put away —
/// a bar under it names it and one tap takes it in hand (Show it here). Nothing over the picture
/// (Nov 6 2026), and the moment the Mac connects looks exactly like the live glance it becomes —
/// the window's last picture in the same frame, the bar in the same place, only its words and
/// whether Show it here can be pressed yet differ (Nov 7 2026: the bar dropped and the button
/// jumped as it went live). Nothing watched yet: the picked app on a plate of the window's bezel
/// and the same tap; or what's missing — a Mac to pair, a Mac to connect.
struct DuoGlance: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var watcher: Watcher
    /// A folded half: the picture fills it, edge to edge.
    var fill: Bool
    /// The laptop's screen: no bezel, no corner.
    var edge = false
    /// Built but hidden behind the window in hand (`DuoMacHalf`): its window has no viewer.
    var dormant = false
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    /// The pick's window as it last looked (Nov 3 2026): on the plate while the Mac connects.
    @State private var kept: UIImage?

    private var bezelWidth: CGFloat { edge ? 0 : fill ? DuoLook.halfBezel : WatchLook.bezelWidth }
    private var corner: CGFloat { edge ? DuoLook.edgeCorner : fill ? DuoLook.halfCorner : WatchLook.bezel }

    /// Where the glance's window would come from: the pick, or the whole screen for the Clipboard
    /// and Where I'm typing (as `openWindowForPose` opens them).
    private var keptKey: String? {
        let pick = model.selection.target
        let place: TargetRef = { if case .app = pick { return pick } else { return model.reach.wholeScreenTarget } }()
        return WindowSnapshots.key(mac: model.pairedMac?.id, target: place)
    }

    var body: some View {
        let target = model.selection.target
        ZStack {
            // Opening, its last picture already there (the live one dissolves in over it).
            if watcher.isOpen, watcher.hasPicture || watcher.lastPicture != nil {
                // Live, the pictures still coming: the same screen, without its controls.
                pictured(watcher.videoSize ?? watcher.image?.size ?? watcher.lastPicture?.size, connecting: false) {
                    WatchWindow(watcher: watcher, interactive: false, bezelWidth: bezelWidth, corner: corner, fill: true, dormant: dormant)
                }
                .accessibilityElement(children: .contain)
                .accessibilityLabel("\(watcher.name)'s window on your Mac, live")
            } else if model.isPaired, !model.isConnected, model.settling || model.reconnecting, let kept = kept ?? WindowSnapshots.cached(keptKey), kept.size.width > 0, kept.size.height > 0 {
                // The moment it connects at launch: the window as it last looked, laid out as the
                // live glance lays it, so the live one takes its place without a jump — and no alarm.
                pictured(kept.size, connecting: true) { keptScreen(kept) }
                    .transition(.opacity)
            } else if model.isPaired, !model.isConnected, model.settling || model.reconnecting || !model.isUnreachable {
                // The moment it connects (at launch, or looking for it again), nothing kept yet:
                // the pick, and no alarm — only a Mac that wasn't found is news.
                plate
                VStack(spacing: 10) {
                    icon(target, size: 64)
                    Text(Places.appName(target, in: model)).font(.serif(.title2)).foregroundStyle(Ink.ink)
                    HStack(spacing: 8) {
                        ProgressView().tint(Ink.secondary)
                        Text(model.reconnecting ? "Reconnecting to \(model.macName)…" : "Connecting to \(model.macName)").font(.footnote).foregroundStyle(Ink.secondary)
                    }
                    .padding(.horizontal, 14).padding(.vertical, 8)
                    .watchGlass(Capsule())
                }
                .transition(.opacity)
            } else if !model.isPaired || !model.isConnected || model.isNotOpen(target) {
                // Nothing to show, and why — as Apple's own empty states (Nov 5 2026).
                plate
                emptyState(target)
                    .padding(.horizontal, 12)
                    .frame(maxWidth: 420)
                    .transition(.opacity)
            } else {
                plate
                VStack(spacing: 14) {
                    icon(target, size: 64)
                    Text(Places.appName(target, in: model)).font(.serif(.title2)).foregroundStyle(Ink.ink)
                    Text(target == .clipboard || target == .frontApp ? "Your Mac's whole screen, live."
                         : "Its window on your Mac, live — and your words go there.")
                        .font(.footnote).foregroundStyle(Ink.secondary)
                    showButton
                }
                .multilineTextAlignment(.center)
                .padding(.horizontal, 28)
                .frame(maxWidth: 360)
            }
        }
        .task(id: keptKey) { kept = WindowSnapshots.load(keptKey) }
        .animation(.easeInOut(duration: 0.25), value: model.settling)
        .animation(.easeInOut(duration: 0.25), value: model.reconnecting)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Your Mac")
    }

    /// No Mac paired, the Mac not found, or the pick not open on it: the symbol, the title, one
    /// sentence and the button that fixes it.
    @ViewBuilder private func emptyState(_ target: TargetRef) -> some View {
        if !model.isPaired {
            EmptyState(symbol: "macbook.and.iphone", title: "Pair your Mac",
                       message: "Its windows show up here, live, once it's paired.") {
                Button { model.sheet = .pairing } label: { Label("Pair a Mac", systemImage: "qrcode.viewfinder") }
                    .emptyStateButton()
                    .accessibilityIdentifier("duo-pair")
            }
        } else if !model.isConnected, model.localNetworkDenied {
            EmptyState(symbol: "network.slash", title: "Local Network is off",
                       message: "Turn it on in Settings so Macrophone can find \(model.macName) on this Wi-Fi.") {
                Button("Open Settings") { openAppSettings() }.emptyStateButton()
            }
        } else if !model.isConnected {
            EmptyState(symbol: "laptopcomputer.slash", title: "Can't find \(model.macName)",
                       message: "Make sure it's awake with Macrophone open — its windows show up here when it is.") {
                MacNotFoundAction()
            }
        } else if case let .app(bundleID, _, _) = target {
            // The pick isn't open on the Mac: open it from here.
            let name = Places.appName(target, in: model)
            ContentUnavailableView {
                Label { Text("\(name) isn't open") } icon: { icon(target, size: 64) }
            } description: {
                Text("Open it on your Mac to see its window here.")
            } actions: {
                Button("Open \(name)") { model.openOnMac(MacApp(bundleID: bundleID, name: name)) }
                    .emptyStateButton()
                    .accessibilityIdentifier("duo-open-app")
            }
        }
    }

    /// The empty screen: a quiet pane of glass where the window will be (no bezel — Nov 8 2026).
    private var plate: some View {
        Rectangle().fill(.ultraThinMaterial)
            .padding(bezelWidth)
    }

    /// The bar under the picture: one height whatever it says, so nothing above or below it moves.
    static let barHeight: CGFloat = 64

    /// The picture at its own shape, as large as the room over the bar allows (the room's own
    /// shape before a picture is known), at the top, and the bar under it as wide as it.
    private func pictured<Screen: View>(_ aspect: CGSize?, connecting: Bool, @ViewBuilder screen: () -> Screen) -> some View {
        let screen = screen()
        return GeometryReader { geo in
            // What's in front on the Mac, a line under the bar (Nov 7 2026, FrontWindowLine): its
            // room kept while the Mac tells it, so the picture never moves for it.
            let line: CGFloat = model.macTellsFront && geo.size.height - Self.barHeight - FrontWindowLook.room >= 180 ? FrontWindowLook.room : 0
            let room = CGSize(width: geo.size.width, height: max(0, geo.size.height - Self.barHeight - line))
            let frame = Self.fit(aspect, bezel: bezelWidth, in: room)
            let barWidth = max(frame.width, min(geo.size.width, 320))
            VStack(spacing: 0) {
                screen.frame(width: frame.width, height: frame.height)
                glanceBar(connecting: connecting)
                    .frame(width: barWidth, height: Self.barHeight)
                if line > 0 {
                    ZStack {
                        if !dormant, let w = model.frontOffer {
                            FrontWindowLine(window: w, width: barWidth - 28).transition(.opacity)
                        }
                    }
                    .frame(height: FrontWindowLook.height)
                    .animation(.easeInOut(duration: 0.25), value: model.frontOffer)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height, alignment: .top)
        }
    }

    /// A picture of `aspect` (plus its bezel) fitted into `room`; the room itself when unknown.
    static func fit(_ aspect: CGSize?, bezel: CGFloat, in room: CGSize) -> CGSize {
        guard let a = aspect, a.width > 0, a.height > 0, room.width > 2 * bezel, room.height > 2 * bezel else { return room }
        let ratio = a.width / a.height
        var w = room.width
        var h = (w - 2 * bezel) / ratio + 2 * bezel
        if h > room.height { h = room.height; w = (h - 2 * bezel) * ratio + 2 * bezel }
        return CGSize(width: w.rounded(.down), height: h.rounded(.down))
    }

    /// The app, that it's live (or paused, or still connecting), and Show it here on one line.
    private func glanceBar(connecting: Bool) -> some View {
        let target = model.selection.target
        return HStack(spacing: 12) {
            icon(target, size: 32)
            Group { if connecting { connectingWords } else { liveWords } }
                .frame(maxWidth: .infinity, alignment: .leading)
            showButton.fixedSize().disabled(connecting)
        }
        .padding(.horizontal, 14)
    }

    private var connectingWords: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(Places.appName(model.selection.target, in: model)).font(.subheadline.weight(.semibold)).foregroundStyle(Ink.ink).oneLine()
            Text(model.reconnecting ? "Reconnecting to \(model.macName)…" : "Connecting to \(model.macName)…").font(.caption).foregroundStyle(Ink.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    /// The kept picture in the live window's own frame — its bezel and corner — a little dimmed.
    private func keptScreen(_ image: UIImage) -> some View {
        let shape = RoundedRectangle(cornerRadius: corner, style: .continuous)
        return Image(uiImage: image).resizable().aspectRatio(contentMode: .fill)
            .opacity(0.6)
            .clipShape(shape)
            .padding(bezelWidth)
            .accessibilityHidden(true)
    }

    private var liveWords: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(watcher.name).font(.subheadline.weight(.semibold)).foregroundStyle(Ink.ink).oneLine()
            Group {
                switch watcher.phase {
                // (Just the word: the button beside it says how to go on — the longer line was cut.)
                case .paused: Text("Paused").foregroundStyle(Light.ochre)
                // The link dropped: the picture holds, and says so calmly (Nov 5 2026).
                case .reconnecting: Text(watcher.firstConnect && !watcher.appReconnecting ? "Connecting to \(model.macName)…" : "Reconnecting to \(model.macName)…").foregroundStyle(Ink.secondary)
                case .offline: Text("\(model.macName) isn't connected").foregroundStyle(Light.ochre)
                default: Text("Live on your Mac").foregroundStyle(Ink.secondary)
                }
            }
            // Whole, on a second line when a long Mac name needs one: never cut.
            .font(.caption).fixedSize(horizontal: false, vertical: true)
        }
    }

    private var showButton: some View {
        let target = model.selection.target
        return Button { model.showWindowForPose() } label: {
            // (A regular iPhone on its side: the page is narrow — the short word leaves the name its room.)
            Label(Posture.shared.phoneOnSide ? "Show" : "Show it here", systemImage: "eye").fontWeight(.semibold)
        }
            .accessibilityLabel("Show it here")
            .duoProminentButton()
            .disabled(target == .clipboard || target == .frontApp ? !model.watcher.canWatchDesktop : false)
            .accessibilityHint("Takes the window in hand: tap to click, the trackpad, the keyboard and the mic.")
            .accessibilityIdentifier("duo-show")
    }

    @ViewBuilder private func icon(_ target: TargetRef, size: CGFloat) -> some View {
        if let icon = model.liveTarget(for: target)?.icon, let img = UIImage(data: icon) {
            let shape = RoundedRectangle(cornerRadius: size * 0.22, style: .continuous)
            Image(uiImage: img).resizable().frame(width: size, height: size)
                .clipShape(shape)
                // A hairline rim: a dark icon (Terminal) on a dark ground still has its edge.
                .overlay(shape.strokeBorder(Ink.line, lineWidth: 0.5))
                .accessibilityHidden(true)
        } else {
            GlyphPlate(symbol: target == .clipboard || target == .frontApp ? "macwindow.on.rectangle" : "app", tint: Light.cyan, size: size * 0.875)
        }
    }
}

private extension View {
    @ViewBuilder func duoProminentButton() -> some View {
        if #available(iOS 26.0, *) {
            buttonStyle(.glassProminent).tint(Light.cyan).foregroundStyle(Ink.onTint)
        } else {
            buttonStyle(.borderedProminent).tint(Light.cyan).foregroundStyle(Ink.onTint)
        }
    }
}

/// Where the inner screen turns (Oct 25 2026): every way on the Duo's inner screen; the cover,
/// and every other iPhone, stays upright as before (`UISupportedInterfaceOrientations` lists
/// them all; this narrows it). The hinge decides first: UIKit asks while the phone is opening,
/// with the window still on the cover, and "upright only" then kept the app upright and boxed on
/// the open screen (Nov 1 2026).
final class AppDelegate: UIResponder, UIApplicationDelegate {
    func application(_ application: UIApplication, supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask {
        if Posture.shared.hingeOpen { return .all }
        guard let screen = window?.windowScene?.screen ?? window?.screen else { return .portrait }
        let b = screen.bounds.size
        if min(b.width, b.height) >= FoldPose.innerShortSide { return .all }
        // A Duo's cover stays upright; a regular iPhone turns on its side (Dec 5 2026).
        return Posture.shared.hasHinge ? .portrait : .allButUpsideDown
    }
}
