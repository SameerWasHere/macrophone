#if DEBUG
import Foundation
import MacrophoneKit
import SwiftUI
import UIKit

/// Launch hooks for driving screens headlessly. DEBUG builds only. Pass them with
/// `SIMCTL_CHILD_<NAME>=… xcrun simctl launch <udid> com.sameer.macrophone`.
///
/// MACROPHONE_RESET=1                         clear settings, history, queue (not pairings)
/// MACROPHONE_SCREEN=onboarding|main|history|settings|pairing|dictionary|language|diagnostics|sendto|custom|settings-custom|openapp|macs
///                                            |connection (the Mac's page)|awaysetup|settings-pairing|historypage (the newest open)|controls
/// MACROPHONE_SCROLL=middle|bottom|<0…1>      a Settings / History / setup page opens scrolled that far down
///                                            (sendto: Settings › Send to, the full list of places)
/// MACROPHONE_OPEN_APP=<name>                 with SCREEN=openapp: then open that app from the list
///                                            (custom: the Custom cleanup editor from the mic screen; settings-custom: from Settings)
/// MACROPHONE_ONBOARDING_STEP=0|1|3|5|6       which setup step to open on (welcome, voice, get the Mac app, pair,
///                                            test; 2 and 4, the pages before Nov 7 2026, open voice and pair)
/// MACROPHONE_FAKE_TAILSCALE=on|off           this iPhone on Tailscale or not (the away guide, the empty state)
/// MACROPHONE_FAKE_TAILSCALE_APP=1|0          Tailscale's app answers its link (installed) or not
/// MACROPHONE_FAKE_AWAY=tailscale|remote|off  what the Mac shared: a Tailscale address, addresses but no Tailscale, none
/// MACROPHONE_AWAY_TEST_ADDRESS=host:port     the real Test it, dialled at that address (serve's away door on loopback)
/// MACROPHONE_FAKE_AWAY_TEST=works|remoteOff|unreachable|notThisMac|noAddress  what Test it finds (after 0.9 s)
/// MACROPHONE_AWAY_OFFER=1|again            "Use it away from home?" offered afresh (as after a first pairing) / only if never answered
/// MACROPHONE_FAKE_TRANSCRIPT=<text>          a finished dictation, as if spoken (cleanup + delivery run)
/// MACROPHONE_FAKE_CAMERA=1                  the QR scanner sees a Mac's pairing window (store screenshots)
/// MACROPHONE_CLEANUP_BUDGET=<seconds>       cleanup's time budget (to see a partial cleanup)
/// MACROPHONE_FAKE_EARLY=1                    …marked "stopped early"
/// MACROPHONE_FAKE_RECORDING=<text>           the live recording screen, words appearing
/// MACROPHONE_FAKE_HISTORY=1                  four sample history items
/// MACROPHONE_FAKE_PAIRED=<Mac name>          looks paired + connected, with the sample open apps below
///                                            ("Studio Mac|MacBook Air": several, the first active; a swipe on the pill rolls;
///                                            "Studio Mac@offline": paired, the Mac not found; "none": no Mac paired)
/// MACROPHONE_PILL_ROLL=<0…1>                 the pill held mid-roll at that point (with several fake Macs)
/// MACROPHONE_SWITCH_MAC=<Mac name>           once connected, switch to that paired Mac (as a swipe or the list does)
/// MACROPHONE_FAKE_TARGETS=default|long|none|many  stand-in for the Mac's open apps (long: a very long window name; many: 15)
/// MACROPHONE_SEND_TO=clipboard|front|screen|<app name>  the Send-to choice (as if picked; screen = the Whole Screen)
/// MACROPHONE_SEND=1|0                        Paste & send on / off for it
/// MACROPHONE_CLEANUP=off|light|medium|heavy|custom  the cleanup level
/// MACROPHONE_CUSTOM_INSTRUCTIONS=<text>      the Custom level's instructions ("default" = back to Medium's)
/// MACROPHONE_CLEANUP_AVAILABLE=1             treat on-device cleanup as available (the simulator may not have it)
/// MACROPHONE_FAKE_CLEANUP=1                  a stand-in cleaner: the words come back as spoken, marked cleaned at the
///                                            level, so the route (and the Mac) see the level the real model would run
/// MACROPHONE_FAKE_EDIT=1                     the final words edited as cleanup would (Type as I speak's correction)
/// MACROPHONE_FAKE_EDIT_WAIT=<s>              …after this long (the words shimmer while cleanup thinks, then its words wipe in)
/// MACROPHONE_TYPE_LIVE=1|0                   Type as I speak on / off for this run (not saved)
/// MACROPHONE_ROUTE_PROBE=1                   a hidden "debug-route" element reads the last dictation's target/send/cleanup
///                                            (and, at Custom, the instructions the cleaner was given)
/// MACROPHONE_INTENT_TARGET=clipboard|front|<name>  runs Start Dictation the way a Shortcut / control does, with that
///                                            target (needs MACROPHONE_SIM_RECORD; stops after 3 s)
/// MACROPHONE_INTENT_SEND=<place>@<text>[@send|@paste]  runs Send Text's perform() (place: clipboard|front|<name>,
///                                            empty = the pick; no third part = the place's own Send after pasting)
/// MACROPHONE_INTENT_WATCH=<place>             runs Watch's perform() (screen|<name>, empty = the pick)
/// MACROPHONE_FRONT_ACTION=quick|intent|model  Watch What's in Front at launch, before the link is up — through the
///                                            quick action's handler, the intent's perform(), or the model's call
///                                            (MACROPHONE_FRONT_DELAY=<s> first, 0 by default)
/// MACROPHONE_LANDINGS=ignore|ignore-old  drop the Mac's landing reports (a Mac that never confirms / an older one)
/// MACROPHONE_STATUS=queued|delivered|failed|sending|copied|landing|landed-sent|landed-sent-spoken|landed-pasted|landed-clipboard|landed-failed|landed-copied|landed-cancelled|unconfirmed
/// MACROPHONE_EXPLAIN=<sentence>             the status line's control explanation, held (layout checks)
/// MACROPHONE_MIC_ONLY=1                      simulator: the real mic without the recognizer (Filament proof)
/// MACROPHONE_MIC_WORDS=<text>                …with these words appearing as the voice comes in
/// MACROPHONE_DICTIONARY=a,b,c                dictionary words
/// MACROPHONE_DEVICE_NAME=<name>             what this iPhone calls itself
/// MACROPHONE_LANGUAGE=<id>                   recognizer language
/// MACROPHONE_OPEN_URL=<url>                  handled exactly like onOpenURL (simctl openurl asks "Open in…?" first)
/// MACROPHONE_PAIR_CODE=<Mac name>            code pairing with the Mac of that name
/// MACROPHONE_UNPAIR=1|<Mac name>            forget the active Mac, or the paired Mac of that name (tells it, if reachable)
/// MACROPHONE_RESEND_LATEST=1                 resend the last dictation (same id) after a few seconds
/// MACROPHONE_RECORD=<seconds>                really record from the mic for that long, then stop
/// MACROPHONE_AUDIO_FILE=<path>               record that audio file instead of the mic (real speed), then stop
/// MACROPHONE_PAIRING=connecting|code|paired|failed|expired  the pairing panel in that phase
/// MACROPHONE_WATCH=1                         open Watching on the Send-to choice once the Mac is connected
/// MACROPHONE_WATCH=rest                      the same, from the screen at rest (nothing opened first):
///                                            open (the Dock's second tap), show (the Duo glance's Show it here),
///                                            close, pick@<app>, sheet@settings|history|controls|openapp|none
/// MACROPHONE_WATCH_ACTIONS=a,b,c             …then do these 2 s apart (MACROPHONE_WATCH_PACE=<s> for another pace;
///                                            wait@<s> is a pause of its own): escape, arrowUp, arrowDown, returnKey,
///                                            tap@0.2@0.5 (a click there), pan / scroll (what one finger does),
///                                            answer@1 (the window's question, second answer), keys, done (closes it;
///                                            the Duo's inner screen: the glance), say@<words> (the mic opening with
///                                            those words while the window shows),
///                                            next / prev (the next or previous window), attend@<bundle>@<window>
///                                            (what tapping an alert does), fit@larger|largest|normal (Aa),
///                                            sound (the Sound button's tap), mic (the mic opening, for the sound),
///                                            newest (Newest's tap)
/// MACROPHONE_SOUND=1                         Sound held on for this run (nothing stored; a real launch reads off)
/// MACROPHONE_SOUND_TIMING=1                  a line each second of the Mac's sound: held, latency, underruns
///                                            page@keyboard|mic|trackpad (tappage@…: as the cover's buttons do it), point@dx@dy (the trackpad's pointer, phone
///                                            points), click@2 (a click at the pointer, with its count), rclick,
///                                            drag@dx@dy (press, move, release), tap@0.2@0.5@2 (a double-click there),
///                                            type@<words> (as the keyboard would), mod@command (a sticky modifier),
///                                            key@cmd+shift+f5, appswitch (⌘ held, Tab),
///                                            undo (the chip's Undo), shake (the phone shaken: Undo Paste into ‹App›?)
/// MACROPHONE_UNDO_LIFE=<s>                   how long after a landing Undo is offered (the chip's life; 28 s otherwise)
/// MACROPHONE_VIDEO=0                       a phone from before video: the Mac sends pictures (to compare the two)
/// MACROPHONE_PAD_DEMO=1|scroll               the trackpad plays its dots: a finger sweeping, a double-click, a fold's wave (scroll: two fingers scrolling)
/// MACROPHONE_FRAME=375x667                   the mic screen in a smaller phone's frame (an SE: compact < 700pt) on this simulator
///                                            — or the Duo's inner screen (951x669 on its side, 669x951 upright), drawn to
///                                            scale on a smaller one with its bars stood in for (`frameInsets`)
/// MACROPHONE_POSTURE=closed|portrait|landscape|laptop|book[@<angle>]  the iPhone Duo held that way (the hinge and the fold's
///                                            region stood in for; the fold runs across an upright frame — the laptop,
///                                            portrait — and down one on its side — the book, landscape — at the screen's
///                                            middle), e.g. MACROPHONE_FRAME=669x951 MACROPHONE_POSTURE=laptop@112
/// MACROPHONE_KBD_DUMP=1                      logs "KBD frame top … keys from …" each time the keyboard page's keyboard shows
///                                            (the laptop's hinge band: the frame starts 20 pt above the fold, the keys ~50 below)
/// MACROPHONE_FAKE_KEYBOARD=<height>          the keyboard page draws a stand-in keyboard of that height inside the frame
///                                            (with the Mac's bar above it) instead of raising the simulator's own — the
///                                            inner screen's layout at its real proportions, since the cover's keyboard
///                                            rises over a scaled frame at 1:1
/// MACROPHONE_DUO_HEADER=held                 a folded pose's overlay header never fades
/// MACROPHONE_MIC_LOOK=pressed|holding|starting|finishing|sending|sent|queued|error|disabled
///                                            holds one of the mic button's looks (the Thread and the sky follow; holding
///                                            pairs with MACROPHONE_FAKE_RECORDING for "let go to send")
/// MACROPHONE_DOCK_SCRUB=1                    a finger slides along the Dock and back, 3 s after it shows (the swell, the names)
/// MACROPHONE_HITCH=1                         time each action to the next frame (`HitchProbe`), marked in recordings
/// MACROPHONE_NO_WARMUP=1                     skip the first open's warm-up after launch (`MainView.warmPanel`), to compare
/// MACROPHONE_A11Y=motion,transparency,contrast  the mic button as under Reduce Motion / Reduce Transparency / Increase
///                                            Contrast (the simulator can't flip those live; the button alone honours this)
/// MACROPHONE_TYPE=xxxLarge|accessibility1…5  the whole app at that Dynamic Type size
/// MACROPHONE_MIC_TIMING=1                    prints the mic light's main-thread cost per frame when the mic closes
/// MACROPHONE_FAKE_DISPLAYS=1                two displays, without a Mac that has them (the menus' Whole Screen entries)
/// MACROPHONE_FAKE_WALLPAPER=1               the Mac's desktop picture is the drawn demo gradient (`model.wallpaper.image`),
///                                            whatever a Mac sends — for screenshots without a Mac
/// MACROPHONE_REACH=a,b,c                     once connected, 2 s apart: whole@<display id> (that display's whole screen),
///                                            whole (the last one picked), control@volumeUp|mute|playPause|…, wake
///                                            (Wake Your Mac, connected or not), controls (the window view's Mac Controls)
/// MACROPHONE_WAKE_PORT=<n>                   Wake Your Mac also sends to this UDP port (mpctl serve --wake-port counts them)
enum DebugHooks {
    /// `MACROPHONE_TYPE`, as a Dynamic Type size.
    static var typeSize: DynamicTypeSize? {
        switch env["MACROPHONE_TYPE"] {
        case "large": return .large
        case "xLarge": return .xLarge
        case "xxLarge": return .xxLarge
        case "xxxLarge": return .xxxLarge
        case "accessibility1": return .accessibility1
        case "accessibility2": return .accessibility2
        case "accessibility3": return .accessibility3
        case "accessibility4": return .accessibility4
        case "accessibility5": return .accessibility5
        default: return nil
        }
    }

    static let env = ProcessInfo.processInfo.environment
    static var fakeCamera: Bool { env["MACROPHONE_FAKE_CAMERA"] == "1" }
    /// `MACROPHONE_FAKE_KEYBOARD`: a stand-in keyboard of this height on the keyboard page.
    static var fakeKeyboard: CGFloat? { env["MACROPHONE_FAKE_KEYBOARD"].flatMap(Double.init).map { CGFloat($0) } }
    /// `MACROPHONE_DUO_HEADER=held`: the folded poses' overlay header stays.
    static var duoHeaderHeld: Bool { env["MACROPHONE_DUO_HEADER"] == "held" }

    /// A smaller phone's screen, drawn in the middle of this one (a 20pt status bar, like an SE's).
    static var frame: CGSize? {
        guard let v = env["MACROPHONE_FRAME"] else { return nil }
        let p = v.split(separator: "x").compactMap { Double($0) }
        return p.count == 2 ? CGSize(width: p[0], height: p[1]) : nil
    }

    /// The system's bars on the frame's screen, as his Duo reports them (Nov 1 2026, from its
    /// diagnostics log): on its side the vertical bar takes 84 pt on the trailing side and the
    /// home indicator 34 at the foot (`landscape (180°, 867×635)`); upright, 116 pt go top and
    /// bottom (`laptop (105°, 669×835)`) — read here as the camera side's status bar, 82, and the
    /// home indicator, 34 (which is which needs a real Duo; the scene's size is right either
    /// way). A smaller phone's frame keeps an SE's 20 pt status bar.
    static var frameInsets: EdgeInsets? {
        guard let f = frame else { return nil }
        guard min(f.width, f.height) >= 600 else { return EdgeInsets(top: 20, leading: 0, bottom: 0, trailing: 0) }
        return f.width > f.height ? EdgeInsets(top: 0, leading: 0, bottom: 34, trailing: 84)
                                  : EdgeInsets(top: 82, leading: 0, bottom: 34, trailing: 0)
    }

    /// Runs before the model exists.
    static func early() {
        let d = UserDefaults.standard
        if env["MACROPHONE_RESET"] == "1" {
            for key in d.dictionaryRepresentation().keys where key.hasPrefix("settings.") || key.hasPrefix("onboarding.") || key.hasPrefix("link.") || key.hasPrefix("away.") {
                d.removeObject(forKey: key)
            }
            try? FileManager.default.removeItem(at: AppFiles.history)
            try? FileManager.default.removeItem(at: AppFiles.queue)
            try? FileManager.default.removeItem(at: AppFiles.log)
        }
        // MACROPHONE_FORGET_WINDOWS=1 (Nov 8 2026, round 3): the first open's state — no view shape
        // remembered for any pose, no view kept per app, no kept pictures — with the pairing kept.
        if env["MACROPHONE_FORGET_WINDOWS"] == "1" {
            for key in d.dictionaryRepresentation().keys where key.hasPrefix("watch.viewSize") || key.hasPrefix("watch.view.")
                || key.hasPrefix("watch.fit") || key.hasPrefix("watch.ownSize") {
                d.removeObject(forKey: key)
            }
            WindowSnapshots.forgetAll()
        }
        if let screen = env["MACROPHONE_SCREEN"] {
            d.set(screen != "onboarding", forKey: "onboarding.done")
            if screen != "onboarding" { d.set(true, forKey: "link.networkExplained") }
        }
        if env["MACROPHONE_AWAY_OFFER"] == "1" { d.removeObject(forKey: "away.offered") }
        if let s = env["MACROPHONE_ONBOARDING_STEP"].flatMap(Int.init) {
            d.set(s, forKey: "onboarding.step")
            d.set(false, forKey: "onboarding.done")
        }
        if let words = env["MACROPHONE_DICTIONARY"] {
            d.set(DictionaryPass.normalize(words.split(separator: ",").map(String.init)), forKey: Settings.K.dictionary)
        }
        if let lang = env["MACROPHONE_LANGUAGE"] { d.set(lang, forKey: Settings.K.language) }
        if let name = env["MACROPHONE_DEVICE_NAME"] { d.set(name, forKey: Settings.K.deviceName) }
        if let text = env["MACROPHONE_CUSTOM_INSTRUCTIONS"] {
            if text == "default" { d.removeObject(forKey: Settings.K.customInstructions) } else { d.set(text, forKey: Settings.K.customInstructions) }
        }
    }

    /// `MACROPHONE_FAKE_EDIT=1`: a stand-in cleanup that changes the words the way Medium often does
    /// (filler out, a capital, a full stop), so Type as I speak's correction at the end shows.
    static func fakeEdit(_ raw: String) -> String {
        var words = raw.split(separator: " ").map(String.init).filter { !["um", "uh"].contains($0.lowercased()) }
        if let f = words.first { words[0] = f.prefix(1).uppercased() + f.dropFirst() }
        let s = words.joined(separator: " ")
        return s.hasSuffix(".") ? s : s + "."
    }

    /// The stand-in cleaner (`MACROPHONE_FAKE_CLEANUP`): what the real one would be told, without the model.
    static func fakeClean(_ raw: String, level: CleanupLevel, dictionary: [String]) -> CleanupResult {
        _ = CleanupPrompts.instructions(level: level, dictionary: dictionary)
        return CleanupResult(cleaned: raw)
    }

    static var settingsPath: [SettingsRoute] {
        switch env["MACROPHONE_SCREEN"] {
        case "dictionary": return [.dictionary]
        case "language": return [.language]
        case "diagnostics": return [.diagnostics]
        case "settings-custom": return [.customCleanup]
        case "sendto": return [.sendTo]
        case "connection": return [.connection]
        case "awaysetup": return [.connection, .awaySetup]
        case "settings-pairing": return [.pairing]
        default: return []
        }
    }

    /// Apps a developer has open, newest first. Icons are drawn here (glyphs, not the apps' own).
    @MainActor static func sampleApps(long: Bool = false) -> [LiveTarget] {
        let now = Date()
        var list = [
            LiveTarget(bundleID: "com.anthropic.claudefordesktop", appName: "Claude", icon: icon("sparkle", 0.85, 0.47, 0.34), lastActive: now),
            LiveTarget(bundleID: "com.apple.MobileSMS", appName: "Messages", icon: icon("message.fill", 0.20, 0.78, 0.35), lastActive: now - 60),
            LiveTarget(bundleID: "com.apple.Terminal", appName: "Terminal", windowTitle: "claude", windowKey: "41", icon: icon("terminal.fill", 0.16, 0.17, 0.20), lastActive: now - 120),
            LiveTarget(bundleID: "com.apple.Notes", appName: "Notes", icon: icon("note.text", 0.96, 0.78, 0.25), lastActive: now - 600),
            LiveTarget(bundleID: "com.tinyspeck.slackmacgap", appName: "Slack", icon: icon("number", 0.29, 0.13, 0.33), lastActive: now - 3_600),
        ]
        if long {
            list.insert(LiveTarget(bundleID: "com.apple.Terminal", appName: "Terminal",
                                   windowTitle: "claude — ~/Projects/macrophone/Packages/MacrophoneKit — 120×40",
                                   windowKey: "77", icon: icon("terminal.fill", 0.16, 0.17, 0.20), lastActive: now + 1), at: 0)
        }
        return list
    }

    @MainActor private static func icon(_ symbol: String, _ r: CGFloat, _ g: CGFloat, _ b: CGFloat) -> Data? {
        let size = CGSize(width: 64, height: 64)
        let img = UIGraphicsImageRenderer(size: size).image { _ in
            UIColor(red: r, green: g, blue: b, alpha: 1).setFill()
            UIBezierPath(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: 14).fill()
            let cfg = UIImage.SymbolConfiguration(pointSize: 30, weight: .semibold)
            if let s = UIImage(systemName: symbol, withConfiguration: cfg)?.withTintColor(.white, renderingMode: .alwaysOriginal) {
                s.draw(in: CGRect(x: (64 - s.size.width) / 2, y: (64 - s.size.height) / 2, width: s.size.width, height: s.size.height))
            }
        }
        return img.pngData()
    }

    /// "clipboard", "front", or an open app's name → a target.
    @MainActor static func target(named to: String, in model: AppModel) -> TargetRef? {
        switch to {
        case "clipboard": return .clipboard
        case "front": return .frontApp
        case "screen": return model.reach.wholeScreenTarget
        default:
            if let t = model.liveTargets.first(where: { $0.title == to || $0.appName == to }) { return t.ref }
            // A sample app that isn't open now (MACROPHONE_FAKE_TARGETS=none): picked anyway, so it shows as closed.
            if let t = sampleApps(long: true).first(where: { $0.title == to || $0.appName == to }) { return t.ref }
            return nil
        }
    }

    /// A Send To place as Shortcuts and Siri see it (`TargetQuery`, over the cached open apps):
    /// "clipboard", "front", "screen", else the first whose name is or contains this.
    @MainActor static func intentEntity(named to: String, in model: AppModel) -> TargetEntity? {
        switch to {
        case "clipboard": return .clipboard
        case "front": return .front
        case "screen": return .wholeScreen
        default:
            let all = TargetQuery().all()
            return all.first { $0.name == to } ?? all.first { $0.name.localizedStandardContains(to) }
        }
    }

    /// `MACROPHONE_SCROLL`: 2.5 s after the hooks run (`MACROPHONE_SCROLL_AFTER`), the frontmost sheet's tallest scroll view (a Form, a List,
    /// a setup page) is scrolled that far down — the lower sections of a long page, shot without a finger.
    @MainActor static func scrollFrontSheet() {
        guard let v = env["MACROPHONE_SCROLL"] else { return }
        let f: CGFloat = v == "bottom" ? 1 : v == "middle" ? 0.5 : CGFloat(Double(v) ?? 0)
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64((Double(env["MACROPHONE_SCROLL_AFTER"] ?? "2.5") ?? 2.5) * 1e9))
            let windows = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows)
            // The frontmost presented controller of each window (a paired phone has more than one).
            let tops: [UIViewController] = windows.compactMap { w in
                guard var top = w.rootViewController, top.presentedViewController != nil else { return nil }
                while let p = top.presentedViewController { top = p }
                return top
            }
            func scrollViews(_ v: UIView) -> [UIScrollView] {
                ((v as? UIScrollView).map { [$0] } ?? []) + v.subviews.flatMap(scrollViews)
            }
            let all = tops.flatMap { scrollViews($0.view) }.filter { !$0.isHidden && $0.window != nil && $0.contentSize.height > $0.bounds.height }
            guard let sv = all.max(by: { $0.contentSize.height < $1.contentSize.height }) else { return }
            // A lazy list measures its rows as they come into view, so its height grows as it
            // scrolls: aim again until it holds still.
            for _ in 0..<6 {
                let maxY = sv.contentSize.height + sv.adjustedContentInset.bottom - sv.bounds.height
                let minY = -sv.adjustedContentInset.top
                sv.setContentOffset(CGPoint(x: 0, y: minY + (maxY - minY) * f), animated: false)
                sv.layoutIfNeeded()
                try? await Task.sleep(nanoseconds: 120_000_000)
            }
        }
    }

    @MainActor static func apply(_ model: AppModel) {
        scrollFrontSheet()
        // An alert from the Mac, posted here after N seconds (the notification's look, with a picture).
        if let after = env["MACROPHONE_FAKE_ALERT"].flatMap(Double.init) {
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: UInt64(after * 1e9))
                let picture = UIGraphicsImageRenderer(size: CGSize(width: 900, height: 600)).jpegData(withCompressionQuality: 0.7) { c in
                    UIColor(white: 0.12, alpha: 1).setFill(); c.fill(CGRect(x: 0, y: 0, width: 900, height: 600))
                    UIColor.systemGreen.setFill(); c.fill(CGRect(x: 40, y: 60, width: 520, height: 22))
                    UIColor.white.setFill(); for i in 0..<12 { c.fill(CGRect(x: 40, y: 110 + i * 36, width: 300 + (i * 37) % 420, height: 14)) }
                }
                AgentAlerts.shared.post(MacAlert(ref: .app(bundleID: "com.apple.Terminal", windowKey: "42", name: "Terminal"), appName: "Terminal",
                                                 title: "npm run build — ~/web", kind: .finished, headline: "Build finished",
                                                 detail: "Compiled 214 files in 41 s, no errors", jpeg: picture))
            }
        }
        if let mac = env["MACROPHONE_FAKE_PAIRED"] {
            model.debugFakePairing(mac: mac)
            if env["MACROPHONE_FAKE_TARGETS"] == nil { model.debugFakeTargets(sampleApps()) }
        }
        switch env["MACROPHONE_FAKE_TARGETS"] {
        case "default"?: model.debugFakeTargets(sampleApps())
        case "long"?: model.debugFakeTargets(sampleApps(long: true))
        case "none"?: model.debugFakeTargets([])
        case "many"?:
            // Fifteen apps: the dock scrolls, the pick kept in view.
            let more: [(String, String, CGFloat, CGFloat, CGFloat)] = [("Mail", "envelope.fill", 0.2, 0.5, 0.95), ("Xcode", "hammer.fill", 0.15, 0.45, 0.9),
                        ("Cursor", "cursorarrow", 0.1, 0.1, 0.12), ("ChatGPT", "bubble.left.fill", 0.1, 0.6, 0.5),
                        ("Linear", "line.3.horizontal", 0.35, 0.35, 0.8), ("Ghostty", "terminal", 0.2, 0.2, 0.3),
                        ("Safari", "safari.fill", 0.2, 0.55, 0.95), ("Obsidian", "diamond.fill", 0.45, 0.3, 0.75),
                        ("Discord", "gamecontroller.fill", 0.35, 0.4, 0.9), ("Things", "checkmark.square.fill", 0.25, 0.5, 0.95)]
            model.debugFakeTargets(sampleApps() + more.enumerated().map { i, a in
                LiveTarget(bundleID: "debug.\(a.0.lowercased())", appName: a.0, icon: icon(a.1, a.2, a.3, a.4),
                           lastActive: Date() - Double(4_000 + i * 60))
            })
        default: break
        }
        if env["MACROPHONE_FAKE_NEEDS"] == "1" { model.debugFakeNeeds() }
        MacReach.debugHooks(model)
        if let dir = env["MACROPHONE_WIDGET_SHOT"] {
            Task { try? await Task.sleep(nanoseconds: 1_500_000_000); DebugWidgetShot.run(to: dir) }
        }
        if let to = env["MACROPHONE_SEND_TO"], let t = target(named: to, in: model) { model.pick(t) }
        if let send = env["MACROPHONE_SEND"] { model.setSend(send == "1") }
        // MACROPHONE_SEND_FILE=<name in the app's Documents>[@downloads]: sends it once the Mac is
        // connected, as Send a File… does (@downloads: as Save to Mac's Downloads does).
        if let spec = env["MACROPHONE_SEND_FILE"] {
            let parts = spec.components(separatedBy: "@")
            let url = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent(parts[0])
            Task {
                for _ in 0..<60 where !model.canAttach { try? await Task.sleep(nanoseconds: 250_000_000) }
                try? await Task.sleep(nanoseconds: 800_000_000)
                model.attachToDownloads = parts.dropFirst().first == "downloads"
                model.sendFile(url)
            }
        }
        if let level = env["MACROPHONE_CLEANUP"].flatMap(CleanupLevel.init(rawValue:)) { model.setCleanupLevel(level) }
        if env["MACROPHONE_FAKE_HISTORY"] == "1" { model.debugSeedHistory() }
        if let which = env["MACROPHONE_UNPAIR"] {
            Task {
                if which == "1" { await model.unpair() }
                else if let mac = model.pairedMacs.first(where: { $0.name == which }) { await model.unpair(mac.id) }
            }
        }
        if let name = env["MACROPHONE_SWITCH_MAC"] {
            Task {
                for _ in 0..<40 where !model.isConnected { try? await Task.sleep(nanoseconds: 250_000_000) }
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                if let mac = model.pairedMacs.first(where: { $0.name == name }) { model.switchMac(to: mac.id) }
            }
        }
        if let to = env["MACROPHONE_INTENT_TARGET"] {
            let id: String? = {
                switch target(named: to, in: model) {
                case .clipboard?: return TargetEntity.clipboardID
                case .frontApp?: return TargetEntity.frontID
                case let .app(bid, key, _)?: return "app:\(bid)#\(key ?? "")"
                case nil: return nil
                }
            }()
            Task {
                try? await Task.sleep(nanoseconds: UInt64((Double(env["MACROPHONE_FAKE_DELAY"] ?? "2.5") ?? 2.5) * 1e9))
                await IntentBridge.startRecording(targetID: id, name: to)
                try? await Task.sleep(nanoseconds: 3_000_000_000)
                model.stopRecording()
            }
        }
        // Send Text and Watch run through their own perform(), as Shortcuts and Siri run them.
        if let spec = env["MACROPHONE_INTENT_SEND"] {
            let parts = spec.components(separatedBy: "@")
            Task {
                try? await Task.sleep(nanoseconds: UInt64((Double(env["MACROPHONE_FAKE_DELAY"] ?? "2.5") ?? 2.5) * 1e9))
                let entity = parts.first.flatMap { $0.isEmpty ? nil : intentEntity(named: $0, in: model) }
                let send: Bool? = parts.count > 2 ? parts[2] == "send" : nil
                let intent = SendTextIntent(text: parts.count > 1 ? parts[1] : "", target: entity, sendAfterPasting: send)
                _ = try? await intent.perform()
            }
        }
        if let how = env["MACROPHONE_FRONT_ACTION"] {
            // What's in front on the Mac (Model/FrontWindowHere.swift), cold: the way each one comes in.
            Task {
                try? await Task.sleep(nanoseconds: UInt64((Double(env["MACROPHONE_FRONT_DELAY"] ?? "0") ?? 0) * 1e9))
                switch how {
                case "quick":
                    model.runQuickAction(QuickActions.item(.front, "Watch What's in Front", subtitle: nil, symbol: "macwindow.on.rectangle"))
                case "intent":
                    _ = try? await WatchFrontIntent().perform()
                default:
                    model.watchWhatsInFront()
                }
            }
        }
        if let to = env["MACROPHONE_INTENT_WATCH"] {
            Task {
                try? await Task.sleep(nanoseconds: UInt64((Double(env["MACROPHONE_FAKE_DELAY"] ?? "2.5") ?? 2.5) * 1e9))
                _ = try? await WatchPlaceIntent(target: to.isEmpty ? nil : intentEntity(named: to, in: model)).perform()
            }
        }
        switch env["MACROPHONE_SCREEN"] {
        case "history": model.sheet = .history
        case "settings", "dictionary", "language", "diagnostics", "settings-custom", "sendto", "connection", "awaysetup", "settings-pairing": model.sheet = .settings
        case "historypage": model.sheet = .history
        case "controls": model.sheet = .macControls
        case "custom": model.sheet = .customCleanup
        case "openapp":
            // After the Mac connects, so the list is real (mpctl serve sends a sample list).
            Task {
                for _ in 0..<40 where !model.isConnected { try? await Task.sleep(nanoseconds: 250_000_000) }
                model.sheet = .openApp
                if let name = env["MACROPHONE_OPEN_APP"] {
                    for _ in 0..<40 where model.macApps.isEmpty { try? await Task.sleep(nanoseconds: 250_000_000) }
                    try? await Task.sleep(nanoseconds: 1_500_000_000)
                    if let app = model.macApps.first(where: { $0.name == name }) { model.sheet = nil; model.openOnMac(app) }
                }
            }
        case "pairing": model.sheet = .pairing
        case "macs": model.sheet = .macs
        default: break
        }
        // "again": offered only if it hasn't been answered (the once-ever rule, for the tests).
        if env["MACROPHONE_AWAY_OFFER"] == "1" || env["MACROPHONE_AWAY_OFFER"] == "again" { model.offerAwayIfDue(after: 1.5) }
        if let s = env["MACROPHONE_OPEN_URL"], let url = URL(string: s) {
            model.handleURL(url)
        }
        if let name = env["MACROPHONE_PAIR_CODE"] {
            model.sheet = .pairing
            model.startLink()
            Task {
                for _ in 0..<40 where !model.discoveredMacs.contains(where: { $0.name == name }) { try? await Task.sleep(nanoseconds: 250_000_000) }
                if let mac = model.discoveredMacs.first(where: { $0.name == name }) { await model.pairWithCode(mac) }
            }
        }
        // MACROPHONE_WATCH=rest: the actions run from the screen at rest (nothing opened first).
        if env["MACROPHONE_WATCH"] == "1" || env["MACROPHONE_WATCH"] == "rest" {
            Task {
                for _ in 0..<60 where !model.isConnected { try? await Task.sleep(nanoseconds: 250_000_000) }
                try? await Task.sleep(nanoseconds: 500_000_000)
                if env["MACROPHONE_WATCH"] == "1" { model.watcher.open(model.selection.target) }
                let pace = env["MACROPHONE_WATCH_PACE"].flatMap(Double.init) ?? 2
                for a in (env["MACROPHONE_WATCH_ACTIONS"] ?? "").split(separator: ",").map(String.init) {
                    // wait@<s>: a pause of its own (a flip's pace is MACROPHONE_WATCH_PACE, 2 s otherwise).
                    if a.hasPrefix("wait@"), let s = Double(a.dropFirst(5)) { try? await Task.sleep(nanoseconds: UInt64(s * 1e9)); continue }
                    try? await Task.sleep(nanoseconds: UInt64(pace * 1e9))
                    if a != "show" { HitchProbe.shared.begin(a) }
                    if a == "open" {
                        // The Dock's second tap / Show it here (as they call it: no animation of
                        // their own — the screens animate what changes).
                        DockSpot.shared.watchedAt = .now
                        model.watcher.open(model.selection.target)
                    } else if a == "show" {
                        // The glance's Show it here (as the button calls it).
                        model.showWindowForPose()
                    } else if a == "close" {
                        model.watcher.close()
                    } else if a == "front" {
                        // The "Now on your Mac" line's tap (FrontWindowLine).
                        if let w = model.frontOffer { model.watchFront(w) } else { NSLog("FRONT no line to tap") }
                    } else if a.hasPrefix("sheet@") {
                        let s = String(a.dropFirst(6))
                        model.sheet = s == "settings" ? .settings : s == "history" ? .history : s == "controls" ? .macControls : s == "openapp" ? .openApp : nil
                    } else if a.hasPrefix("pick@") {
                        let name = String(a.dropFirst(5)).lowercased()
                        if let t = model.placeOptions(current: model.selection.target).first(where: { $0.name.lowercased().hasPrefix(name) })?.target {
                            withAnimation(Motion.snap) { model.pick(t) }  // as the Dock's tap does
                        }
                    } else if a.hasPrefix("scroll@") {
                        // scroll@0.5@0.4@0.2: at (0.5, 0.4), content dragged down by 20% of the window.
                        let v = a.split(separator: "@").dropFirst().compactMap { Double($0) }
                        if v.count == 3 { model.watcher.scroll(at: CGPoint(x: v[0], y: v[1]), by: CGVector(dx: 0, dy: v[2])) }
                    } else if a == "sound" {
                        // The Sound button's tap (stores the setting, as a real tap does).
                        model.macAudio.toggle()
                    } else if a == "mic" {
                        // What a mic tap does to the Mac's sound (it stops, then comes back).
                        model.macAudio.micOpening()
                    } else if a.hasPrefix("answer@"), let i = Int(a.dropFirst(7)) {
                        model.watcher.choose(i)
                    } else if a.hasPrefix("fix@") {
                        // fix@<word index>@<new word> (empty takes it out); fixopen@<index> leaves the card up.
                        let v = a.split(separator: "@", omittingEmptySubsequences: false).dropFirst().map(String.init)
                        if let i = v.first.flatMap(Int.init) { model.beginFix(i); if v.count > 1 { model.commitFix(v[1]) } }
                    } else if a == "undo" {
                        model.undoLanded()
                    } else if a == "shake" {
                        // The phone shaken (Device › Shake): Undo Paste into ‹App›? while the chip is up.
                        ShakeToUndo.shaken()
                    } else if a.hasPrefix("fixopen@"), let i = Int(a.dropFirst(8)) {
                        model.beginFix(i)
                    } else if a == "cancelrecord" {
                        // The mic's ×: the recording thrown away.
                        model.cancelRecording()
                    } else if a == "record" || a == "stoprecord" {
                        // The mic button's tap, as pressed (with MACROPHONE_SIM_RECORD's words).
                        if a == "record" { Task { await model.startRecording() } } else { model.stopRecording() }
                    } else if a.hasPrefix("say@") {
                        // The mic opening with these words, while the window shows (the Duo's live words over the picture).
                        model.debugSimulateRecording(String(a.dropFirst(4)))
                    } else if a.hasPrefix("attend@") {
                        // What a tapped alert does: attend@com.apple.Terminal@42
                        let v = a.split(separator: "@").dropFirst().map(String.init)
                        if v.count == 2 { model.openAttention(.app(bundleID: v[0], windowKey: v[1], name: "Terminal — codex ~/api")) }
                    } else if a == "next" || a == "prev" {
                        model.watchStep(a == "next" ? 1 : -1)
                    } else if a == "keys" {
                        model.watcher.showKeys()
                    } else if a == "newest" {
                        // Newest's tap: back to the window's foot (a shot without the button).
                        model.watcher.showNewest()
                    } else if a == "done" {
                        // Done: the window view closes (on the Duo's inner screen, the glance shows).
                        model.watcher.done()
                    } else if a == "alert" || a == "alertoff" {
                        // The Window menu's Alert Me When It Changes / Stop Alerts.
                        if let t = model.watcher.target { model.setAlertWatch(t, on: a == "alert") }
                    } else if a == "fullscreen" || a == "windowed" {
                        // Full Screen (every screen since Nov 8 2026), and back.
                        model.watcher.setFullScreen(a == "fullscreen")
                    } else if a == "screenfit" || a == "screenactual" {
                        // The Whole Screen's Fit to iPhone / Actual Size (Nov 16 2026).
                        model.watcher.setScreenFit(a == "screenfit")
                    } else if a.hasPrefix("fit@"), let f = WatchFit(rawValue: String(a.dropFirst(4))) {
                        model.watcher.setFit(f)
                    } else if a == "pan" || a == "scroll" {
                        model.watcher.setDrag(a == "pan" ? .pan : .scroll)
                    } else if a.hasPrefix("tap@") {
                        let xy = a.split(separator: "@").dropFirst().compactMap { Double($0) }
                        if xy.count >= 2 { model.watcher.click(CGPoint(x: xy[0], y: xy[1]), count: xy.count > 2 ? Int(xy[2]) : 1) }
                    } else if a.hasPrefix("hwkeys@") {
                        // A real keyboard's chord, as its presses would come (XCUITest can't press
                        // Tab, and iOS keeps ⌘Tab): "command+tab+tab" holds ⌘, presses Tab twice,
                        // lets ⌘ go; "option+tab" the stand-in switcher.
                        var held: Set<WatchModifier> = []
                        var heldUsages: [Int] = []
                        for name in a.dropFirst(7).split(separator: "+").map(String.init) {
                            guard let u = HardwareKeyNames.usage(for: name) else { continue }
                            if let m = HardwareKeyNames.modifier(usage: u) {
                                _ = model.watcher.input.hardwarePress(usage: u, characters: "", modifiers: held.union([m]))
                                held.insert(m); heldUsages.append(u)
                            } else {
                                _ = model.watcher.input.hardwarePress(usage: u, characters: name == "tab" ? "\t" : name, modifiers: held)
                                model.watcher.input.hardwareRelease(usage: u, modifiers: held)
                            }
                            try? await Task.sleep(nanoseconds: 300_000_000)
                        }
                        for u in heldUsages.reversed() {
                            if let m = HardwareKeyNames.modifier(usage: u) { held.remove(m) }
                            model.watcher.input.hardwareRelease(usage: u, modifiers: held)
                        }
                    } else if a.hasPrefix("tappage@"), let p = MacInput.Page(rawValue: String(a.dropFirst(8))) {
                        // The cover's page buttons as tapped (on the pages' spring).
                        withAnimation(Motion.settle) { model.watcher.input.show(p) }
                    } else if a.hasPrefix("page@"), let p = MacInput.Page(rawValue: String(a.dropFirst(5))) {
                        model.watcher.input.show(p)
                    } else if a == "hidekeyboard" {
                        // The keyboard bar's hide (Nov 8 2026, round 3): back to the page it rose over.
                        model.watcher.input.hideKeyboard()
                    } else if a.hasPrefix("point@") {
                        let d = a.split(separator: "@").dropFirst().compactMap { Double($0) }
                        if d.count == 2 { for _ in 0..<10 { model.watcher.input.pointerMoved(by: CGVector(dx: d[0] / 10, dy: d[1] / 10), dt: 1.0 / 60) } }
                    } else if a.hasPrefix("click@"), let n = Int(a.dropFirst(6)) {
                        model.watcher.input.tap(count: n)
                    } else if a == "rclick" {
                        model.watcher.input.rightTap()
                    } else if a.hasPrefix("drag@") {
                        let d = a.split(separator: "@").dropFirst().compactMap { Double($0) }
                        if d.count == 2 {
                            model.watcher.input.dragBegan()
                            for _ in 0..<10 { model.watcher.input.dragMoved(by: CGVector(dx: d[0] / 10, dy: d[1] / 10), dt: 1.0 / 60) }
                            model.watcher.input.dragEnded()
                        }
                    } else if a.hasPrefix("type@") {
                        let words = String(a.dropFirst(5))
                        if !KeyboardTextView.debugType(words) { model.watcher.input.typed(WatchTyping(delete: 0, text: words)) }
                    } else if a.hasPrefix("mod@"), let m = WatchModifier(rawValue: String(a.dropFirst(4))) {
                        model.watcher.input.toggle(m)
                    } else if a.hasPrefix("key@") {
                        let parts = a.dropFirst(4).split(separator: "+").map(String.init)
                        model.watcher.input.press(WatchKey(parts.last ?? "", command: parts.contains("cmd"), shift: parts.contains("shift"), control: parts.contains("ctrl"), option: parts.contains("opt")))
                    } else if a == "appswitch" {
                        model.watcher.input.switchApp()
                    } else if let action = WatchAction(rawValue: a) {
                        model.watcher.perform(action)
                    }
                }
            }
        }
        if env["MACROPHONE_CLOUD_SCHEMA"] == "1" {
            // Makes the iCloud record type alerts use (in the container's Development schema).
            Task { await AgentAlerts.shared.debugCreateSchema() }
        }
        if env["MACROPHONE_RESEND_LATEST"] == "1" {
            Task {
                try? await Task.sleep(nanoseconds: 4_000_000_000)
                if let item = model.latest { model.resend(item) }
            }
        }
        if env["MACROPHONE_AUDIO_FILE"] != nil {
            // The file stands in for the mic (Recorder.audioFile); the recording stops after it.
            Task {
                try? await Task.sleep(nanoseconds: 2_500_000_000)
                await model.startRecording()
            }
        }
        if let secs = env["MACROPHONE_RECORD"].flatMap(Double.init) {
            Task {
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                await model.startRecording()
                try? await Task.sleep(nanoseconds: UInt64(secs * 1e9))
                model.stopRecording()
            }
        }
        if let phase = env["MACROPHONE_PAIRING"] {
            let mac = model.pairedMac?.name ?? "Sameer's MacBook Pro"
            switch phase {
            case "connecting": model.pairing = .connecting(mac)
            case "code": model.pairing = .showingCode("482913", mac)
            case "paired": model.pairing = .paired(mac)
            case "failed": model.pairing = .connecting(mac); model.debugFailPairing()
            case "expired": model.pairing = .failed("That QR code is out of date. Scan the one on your Mac now.")
            default: break
            }
            if model.sheet == nil, !model.showOnboarding { model.sheet = .pairing }
        }
        if let text = env["MACROPHONE_FAKE_RECORDING"] {
            model.debugSimulateRecording(text)
        }
        if let status = env["MACROPHONE_STATUS"] {
            let mac = model.pairedMac?.name ?? "Sameer's MacBook Pro"
            switch status {
            case "queued": model.debugSetStatus(.queued)
            case "delivered": model.debugSetStatus(.delivered(mac: mac, detail: "Pasted into Claude", late: false, to: nil))
            case "delivered-prefix": model.debugSetStatus(.delivered(mac: mac, detail: "Sent to Claude", late: false,
                                                                     to: RouteNote(name: "Claude", spoken: "Claude", send: true)))
            case "delivered-spoken": model.debugSetStatus(.delivered(mac: mac, detail: "Sent to Messages", late: false,
                                                                     to: RouteNote(name: "Messages", spoken: "Messages", send: true)))
            case "not-open": model.debugSetStatus(.delivered(mac: mac, detail: "Claude isn't open on your Mac — copied instead", late: false,
                                                             to: RouteNote(name: "Claude", spoken: nil)))
            case "problem": model.debugSetStatus(.problem("Microphone access is off for Macrophone.", openSettings: true))
            case "failed": model.debugSetStatus(.failed(mac: mac, detail: "Accessibility permission is off"))
            case "sending": model.debugSetStatus(.sending(mac: mac, to: nil))
            case "copied": model.debugSetStatus(.copiedOnPhone)
            case "landing": model.debugSetStatus(.landing(mac: mac, to: RouteNote(name: "Claude", spoken: nil, send: true)))
            case "landed-sent": model.debugSetStatus(.landed(Landing(result: .sent, detail: "Sent to Claude", target: TargetRef.app(bundleID: "com.anthropic.claudefordesktop", windowKey: nil, name: "Claude"), to: RouteNote(name: "Claude", spoken: nil, send: true))))
            case "landed-sent-spoken": model.debugSetStatus(.landed(Landing(result: .sent, detail: "Sent to Claude", target: TargetRef.app(bundleID: "com.anthropic.claudefordesktop", windowKey: nil, name: "Claude"), to: RouteNote(name: "Claude", spoken: "Claude", send: true))))
            case "landed-pasted": model.debugSetStatus(.landed(Landing(result: .pasted, detail: "Pasted into Claude", target: TargetRef.app(bundleID: "com.anthropic.claudefordesktop", windowKey: nil, name: "Claude"), to: RouteNote(name: "Claude", spoken: nil, send: true))))
            case "landed-clipboard": model.debugSetStatus(.landed(Landing(result: .copied, detail: "Copied to clipboard", target: .clipboard, to: RouteNote(name: "Clipboard"))))
            case "landed-failed": model.debugSetStatus(.landed(Landing(result: .failed, detail: "The message box in Claude wasn't found", target: TargetRef.app(bundleID: "com.anthropic.claudefordesktop", windowKey: nil, name: "Claude"), to: RouteNote(name: "Claude", spoken: nil, send: true))))
            case "landed-copied": model.debugSetStatus(.landed(Landing(result: .copied, detail: "Claude isn't open — copied instead", target: TargetRef.app(bundleID: "com.anthropic.claudefordesktop", windowKey: nil, name: "Claude"), to: RouteNote(name: "Claude", spoken: nil, send: true))))
            case "landed-cancelled": model.debugSetStatus(.landed(Landing(result: .cancelled, detail: "Paste cancelled", target: TargetRef.app(bundleID: "com.anthropic.claudefordesktop", windowKey: nil, name: "Claude"), to: RouteNote(name: "Claude", spoken: nil, send: true))))
            case "unconfirmed": model.debugSetStatus(.unconfirmed(mac: mac))
            default: break
            }
        }
        if let s = env["MACROPHONE_EXPLAIN"] { model.explain(s, for: 3600) }
        if let text = env["MACROPHONE_FAKE_TRANSCRIPT"] {
            let early = env["MACROPHONE_FAKE_EARLY"] == "1"
            Task {
                // Give the link a moment to connect, as a real dictation would have.
                try? await Task.sleep(nanoseconds: UInt64((Double(env["MACROPHONE_FAKE_DELAY"] ?? "2.5") ?? 2.5) * 1e9))
                model.debugInject(text, stoppedEarly: early)
            }
        }
    }
}

/// MACROPHONE_HITCH=1: how long the main thread is held after a change (Show it here, Done, full
/// screen, every MACROPHONE_WATCH_ACTIONS step) — the time to the next display frame after it, and
/// the longest gap between frames in the 1.2 s after — logged as "HITCH <what>: …" (read it with
/// `simctl spawn <udid> log show --predicate 'eventMessage CONTAINS "HITCH"'`), and a small square at
/// the screen's foot changes colour the moment it starts, for a recording.
@MainActor final class HitchProbe: NSObject {
    static let shared = HitchProbe()
    private var link: CADisplayLink?
    private var start: CFTimeInterval = 0
    private var last: CFTimeInterval = 0
    private var label = ""
    private var gaps: [Double] = []
    private var first: Double?

    func begin(_ what: String) {
        guard DebugHooks.env["MACROPHONE_HITCH"] == "1" else { return }
        link?.invalidate()
        label = what
        start = CACurrentMediaTime()
        last = start
        gaps = []
        first = nil
        let l = CADisplayLink(target: self, selector: #selector(tick(_:)))
        l.add(to: .main, forMode: .common)
        link = l
        // MACROPHONE_HITCH=1 also marks the moment in a recording: a small square in the screen's
        // corner changes colour and is committed at once, before the change is laid out — the
        // frames between it and the first one that moves are the time the main thread held.
        guard let window = UIApplication.shared.connectedScenes.compactMap({ ($0 as? UIWindowScene)?.keyWindow }).first else { return }
        if mark == nil {
            let m = CALayer()
            m.zPosition = 10_000
            window.layer.addSublayer(m)
            mark = m
        }
        marks += 1
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        mark?.frame = CGRect(x: window.bounds.midX - 6, y: window.bounds.maxY - 14, width: 12, height: 12)
        mark?.backgroundColor = (marks % 2 == 0 ? UIColor.systemGreen : UIColor.systemRed).cgColor
        CATransaction.commit()
        CATransaction.flush()
    }
    private var mark: CALayer?
    private var marks = 0

    @objc private func tick(_ l: CADisplayLink) {
        let now = CACurrentMediaTime()
        if first == nil { first = (now - start) * 1000 }
        gaps.append((now - last) * 1000)
        last = now
        guard now - start > 1.2 else { return }
        l.invalidate()
        link = nil
        let slow = gaps.filter { $0 > 25 }.count
        NSLog("HITCH %@: first frame +%.0f ms, longest gap %.0f ms, %d frames, %d over 25 ms", label, first ?? 0, gaps.max() ?? 0, gaps.count, slow)
    }
}
#endif
