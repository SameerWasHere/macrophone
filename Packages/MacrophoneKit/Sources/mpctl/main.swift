import AppKit
import Foundation
import MacrophoneKit

// mpctl — the protocol proof. Two terminals (or two machines on a network under test):
//
//   mpctl serve --name "Test Mac"            # the Mac side: prints a pairing URL + accepts dictations
//   mpctl pair 'macrophone://pair?...'       # the phone side, by QR URL
//   mpctl pair-code [--mac <name>]           # the phone side, by confirmation code
//   mpctl send "hello world" [--count 5] [--resend]
//   mpctl serve --commands                    # …and type "select com.apple.MobileSMS send" to change the choice on the "Mac"
//   mpctl serve --land failed|copied|cancelled  # report that result for every dictation (default: what the target implies)
//   mpctl targets / mpctl select <bundleID|clipboard|front> [--send]
//   mpctl browse
//   mpctl apps / mpctl open <bundleID>        # the Mac's installed apps; open one there
//   mpctl watch [--target <bundleID|front>] [--window <key>] [--seconds 6] [--save DIR] [--action returnKey]
//              prints the connect time, when each picture came (after asking, after the last, after the action);
//              with --features video the frames come as HEVC, are decoded here (decode time printed, --save
//              writes them as PNG); --fit larger|largest|normal asks for readable text; --keyframe asks for
//              a keyframe halfway
//   --features attention,attention-cloud,video   what this "phone" says it understands (any phone-side command)
//   mpctl serve --watch-state permission|unavailable   # answer every watch with that state instead of the demo window
//   mpctl serve --quit com.apple.Notes[,…]     # those apps have quit: left out of the list, a watch of one is answered "isn't open" (notOpen)
//   mpctl serve --remote [--port 47821]       # remote access on: a fixed port, connections from away, the addresses told to phones
//   --dial <host[:port]>                      # phone side: keep this typed address with the pairing (as the phone's Settings does)
//   --no-bonjour                              # phone side: never look with Bonjour — stands in for a network where it finds nothing
//   mpctl roam [--no-bonjour] [--dial …] [--bonjour-after 4] [--seconds 10] [--expect remote|local|home]
//              connects (away or at home), prints PATH changes, sends one dictation; --bonjour-after N turns
//              Bonjour on after N s so a remote link moves home; --expect fails the run if that never happens
//   mpctl serve --jpeg                        # pictures to every phone, even one that named video (a Mac from before)
//   mpctl serve --software                    # encode in software from the start (the hardware encoder is busy elsewhere)
//   mpctl watch --swipe 0.3 [--flick 1500]    # a swipe as the phone sends it: a gesture, then the coast after a flick
//   mpctl put-file <path> [--downloads] [--target …]   # a photo or file as the phone sends it (serve --save-to DIR writes it there)
//   mpctl watch --sound --features video,sound   # Sound on: the tone `serve` sends, decoded and measured (latency, underruns)
//   mpctl watch --sound --sound-home …        # the home buffer even over `relay` (which counts as away): a stalling home link
//   mpctl serve --sound-gap 2                 # the tone pauses for 2 s after 3 s (a gap, not an underrun)
//   mpctl relay --listen 47915 --to 127.0.0.1:47917 [--loss 0.02] [--rtt 80] [--seed 1]
//              a link that loses packets (Lossy.swift): what TCP does with a lost segment — it and
//              everything after it on that connection wait for the resend, one round trip later
//   mpctl probe [--seconds 20] [--every 0.1] [--no-lane]   # watch a busy window and time a ping's
//              round trip the whole while: median / p95 / p99 / max, and the video frames that came
//   mpctl serve --busy                        # the demo window changes every frame (output streaming past)
//   mpctl serve --rounded --reshape           # a Tahoe window's rounded corners, transparent outside them, and the mask the Mac would
//                                             # send (Nov 9 2026: WATCH MASK 53 px at 1400×900); the window takes the shape the phone sends
//   mpctl serve --rounded-black               # the corners painted black, no mask (the phone's pixel-guess fallback)
//   mpctl listen --features windowMask        # prints MASK 53 px at 1192×1084 · N bytes when the window's corners come
//   mpctl encode-bench [--frames 120] [--widths 2560,1600,1000] [--tunings standard,zeroDelay,lowLatency]   # the encoder's tunings: session cost, encode ms, KB, 60 Hz throughput
//   mpctl alpha-bench [--frames 60]           # HEVC vs HEVC-with-alpha on the demo window: encode ms and KB a frame (the mask's alternative)
//   mpctl serve --reshape --reshape-delay 500 # the old `watchShape` path waits that many ms (the Mac's hold); live shapes (a drag) apply at once
//   mpctl serve --no-live-shape               # a Mac from before live shapes: one `watchShape` on release
//   mpctl serve --no-lane / any phone command --no-lane   # a Mac / a phone from before the video lane
//   mpctl serve --datagrams / any phone command --datagrams   # video in UDP datagrams away from home (off by default, Nov 10 2026)
//   mpctl dgram-sim [--rtt 80] [--seconds 60] [--seeds 3]   # TCP lane vs video datagrams in simulated time (no machine load)
//   mpctl serve --stamp                       # each video frame carries when it was encoded (bundleID "stamp:<ns>"): probe prints delivery times
//   mpctl relay … [--reorder 0.05] [--jitter 10]   # also relays UDP on the same port: each datagram lost, late or reordered on its own
//   mpctl serve --permissions accessibility=off,screen=off # what this "Mac" says it's allowed to do
//   mpctl watch --double-click 0.5,0.5 | --drag 0.2,0.5,0.6,0.5 | --hover 0.5,0.5 | --type "words" | --key cmd+shift+f5
//              | --hold command | --app-switch   # the pointer, typing and held keys as the phone sends them (Oct 19 2026)
//   mpctl serve --no-input                     # a Mac from before them: the phone shows no trackpad or keyboard page
//   mpctl serve [--wallpaper <path>]           # the desktop picture a phone naming "wallpaper" gets: the drawn demo, or that image
//   mpctl listen --features wallpaper [--save-wallpaper out.jpg]   # prints WALLPAPER <w>×<h> <KB> KB when it comes (Nov 1 2026)
//   mpctl serve --no-volume                    # a Mac from before it says its volume: the phone's slider has no level, ± still work
//   mpctl serve --volume-after 6               # the volume told 6 s after the welcome (the phone's remembered level shows meanwhile)
//   mpctl listen --features macVolume         # prints VOLUME 56% / VOLUME muted after the welcome and on each change (Nov 7 2026)
//   mpctl serve --front <bundle id>[#<key>]|none [--front-every 20] [--no-front]   # the window in front (Front.swift)
//   mpctl listen --features frontWindow       # prints FRONT <bundle id>#<key> · <app> — <title> after the welcome and on each change
//   mpctl serve --answer-after 6 [--no-chat-answers]   # a dictation sent to an app "answers" 6 s after it lands:
//              the phone gets "‹App› answered you" with the demo window's picture (ANSWER sent …), as the Mac's
//              ReplyWatcher does for a chat the phone wrote to; --no-chat-answers is a Mac from before (Nov 8 2026)
//   (every watch prints WATCH TARGET <bundle id>#<key>; a watch of Where I'm typing ends in "(front)")
//   mpctl watch --target screen --screen-fit 669x951 --features video,fittedScreen   # asks as the phone does; prints SCREEN FIT STATE …
//   mpctl serve [--no-screen-fit] [--screen-fit-cant] [--screen-fit-delay <ms>]   # the Whole Screen fitted to the phone: SCREEN FIT 1004×1426 / SCREEN FIT off (Nov 16 2026)
//   mpctl serve [--awake-desktop] [--awake-blocked] [--awake-no-helper] [--awake-battery N] [--no-awake]
//              Keep Awake (Nov 7 2026): a made-up state; prints AWAKE on / AWAKE off / AWAKE displays off / AWAKE timer 60m
//   mpctl awake on|off|displays-on|displays-off|timer <min>|restore|status   # as the phone asks; prints KEEP AWAKE … back
//   mpctl cleanup-eval [--file samples.json] [--level medium]
//
// State lives in ~/.mpctl/<role> (or --state DIR) so a serve and a phone can coexist.

let args = Array(CommandLine.arguments.dropFirst())

func flag(_ name: String) -> String? {
    guard let i = args.firstIndex(of: name), i + 1 < args.count else { return nil }
    return args[i + 1]
}
func has(_ name: String) -> Bool { args.contains(name) }

func stateDir(_ role: String) -> URL {
    if let s = flag("--state") { return URL(fileURLWithPath: (s as NSString).expandingTildeInPath) }
    return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".mpctl/\(role)")
}

func identity(_ role: String, name: String) -> DeviceIdentity {
    let url = stateDir(role).appendingPathComponent("identity.json")
    if let d = try? Data(contentsOf: url), var id = try? JSONDecoder().decode(DeviceIdentity.self, from: d) {
        id.name = name
        return id
    }
    let id = DeviceIdentity(id: UUID(), name: name)
    try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try? JSONEncoder().encode(id).write(to: url)
    return id
}

func stdout(_ s: String) { print(s); fflush(Foundation.stdout) }

// MARK: serve

@MainActor
final class ServeDelegate: LinkServerDelegate {
    /// Windows on watch (Alerts.swift).
    var alertWatchList: [AlertWatch] = []
    /// The phone's "When a chat answers you" (its hello, then any change); nil: a phone from before.
    var chatAnswers: Bool?
    func clipboard(_ server: LinkServer) async -> (ClipboardItem?, String) {
        (ClipboardItem(text: "git push origin main"), "Copied from your Mac")
    }
    func linkServer(_ server: LinkServer, setClipboard item: ClipboardItem, from peerID: UUID) async -> String {
        stdout("CLIPBOARD SET \(item.text?.count ?? 0) chars"); return "On your Mac's clipboard — press ⌘V to paste"
    }
    /// Pieces of a photo or file, by its id (put back together for --save-to).
    var pieces: [UUID: [Int: Data]] = [:]
    func linkServer(_ server: LinkServer, attachment chunk: AttachmentChunk, from peerID: UUID) async -> (Bool, String)? {
        let downloads = chunk.downloads == true
        stdout("ATTACHMENT piece \(chunk.index + 1)/\(chunk.count) \(chunk.data.count) bytes\(downloads ? " → Downloads" : " → \(chunk.target.displayName)")")
        pieces[chunk.id, default: [:]][chunk.index] = chunk.data
        guard pieces[chunk.id]?.count == chunk.count, let parts = pieces.removeValue(forKey: chunk.id) else { return nil }
        // --save-to DIR: the whole file there, named as the Mac would (never replacing one).
        if let dir = flag("--save-to") {
            let folder = URL(fileURLWithPath: (dir as NSString).expandingTildeInPath)
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let url = SaveToDownloads.freeURL(in: folder, for: chunk.filename)
            let data = (0..<chunk.count).reduce(into: Data()) { $0.append(parts[$1] ?? Data()) }
            try? data.write(to: url)
            stdout("ATTACHMENT saved \(data.count) bytes as \(url.lastPathComponent)")
        }
        return downloads ? (true, "Saved to Downloads on your Mac — shown in Finder") : (true, "Added to Claude — say what it's for")
    }
    var received = 0
    func linkServer(_ server: LinkServer, approveCode code: String, phoneName: String) async -> Bool {
        stdout("\n“\(phoneName)” wants to pair. Code on the Mac: \(code)")
        if has("--auto-approve") { stdout("(auto-approved)"); return true }
        stdout("Does it match the phone? [y/N] ")
        let answer = await Task.detached { readLine() }.value
        return answer?.lowercased().hasPrefix("y") == true
    }
    func linkServer(_ server: LinkServer, didPair peer: PairedPeer) { stdout("PAIRED with \(peer.name)") }
    func linkServer(_ server: LinkServer, didUnpair peerID: UUID) { stdout("UNPAIRED by phone") }
    func linkServer(_ server: LinkServer, peerConnected peer: PairedPeer, appVersion: String, os: String) {
        // Alerts: a phone that understands them hears, after a while, that the codex window (one it
        // isn't watching) is asking — read off that window's picture like the Mac app does.
        if (server.phones(with: Attention.feature) + server.phones(with: MacAlerts.feature)).contains(peer.id), flag("--no-attention") == nil {
            let codex = LiveTarget(bundleID: "com.apple.Terminal", appName: "Terminal", windowTitle: "codex — ~/api", windowKey: "42")
            let demo = self.demo(for: codex.ref)
            demo.finish()
            Task {
                try? await Task.sleep(nanoseconds: UInt64((Double(flag("--attention-after") ?? "8") ?? 8) * 1e9))
                guard let image = demo.image(), let p = await PromptVision.read(image) else { stdout("ATTENTION none read"); return }
                let a = Attention(ref: codex.ref, appName: "Terminal", title: codex.title, question: p.question, promptID: p.id)
                if server.phones(with: MacAlerts.feature).contains(peer.id) {
                    // Every alert one way, with a picture (the Mac's AlertCenter).
                    var m = MacAlert(ref: codex.ref, appName: "Terminal", title: codex.title, kind: .asking,
                                     headline: AlertWords.headline(.asking, app: "Terminal", newLines: []),
                                     detail: p.question, promptID: p.id, jpeg: MacAlerts.jpeg(image))
                    m.answers = p.choices.map(\.label)
                    await server.send(.macAlert(m), to: peer.id)
                } else {
                    await server.send(.attention(a), to: peer.id)
                }
                stdout("ATTENTION sent: \(codex.title) — \(p.question ?? "-")")
            }
        }
        if let on = ChatAnswers.choice(in: server.phoneFeatures(peer.id)) { chatAnswers = on; stdout("CHAT ANSWERS \(on ? "on" : "off") (hello)") }
        stdout("CONNECTED \(peer.name) (\(os), v\(appVersion))\(server.isRemote(peer.id) ? " from away" : "")")
        if has("--verbose") { stdout("FEATURES \(server.phoneFeatures(peer.id).sorted().joined(separator: " "))") }
        MacReachDemo.tell(server, peer.id)
    }
    func linkServer(_ server: LinkServer, peerDisconnected peerID: UUID) { stdout("DISCONNECTED") }
    func linkServer(_ server: LinkServer, deliver dictation: Dictation, delayed: Bool, from peer: PairedPeer) async -> (DeliveryOutcome, String?) {
        received += 1
        // The end of a dictation typed live: pieces still on their way first, then the plan.
        if dictation.livePieces != nil { await LiveDemo.waitAndFinish(dictation) }
        let route = dictation.target.map { " → \($0.displayName)\(dictation.send == true ? " + send" : "")\(dictation.targetSpoken == true ? " (said)" : "")" } ?? ""
        stdout("RECEIVED #\(received)\(delayed ? " (delayed)" : "")\(route) [\(dictation.cleanupLevel.rawValue)]: \(dictation.text)")
        // Then, like the Mac after its countdown and paste: where it landed (--land <result> forces one).
        let forced = flag("--land").flatMap(LandingResult.init(rawValue:))
        let name = dictation.target?.displayName ?? "Clipboard"
        let result: LandingResult = forced ?? {
            switch dictation.target {
            case .app?, .frontApp?: return dictation.send == true && !delayed ? .sent : .pasted
            default: return .copied
            }
        }()
        let detail: String
        switch result {
        case .sent: detail = "Sent to \(name)"
        case .pasted: detail = "Pasted into \(name)"
        case .copied: detail = dictation.target.map { if case .clipboard = $0 { return "Copied to clipboard" } else { return "\(name) isn't open — copied to your Mac's clipboard instead" } } ?? "Copied to clipboard"
        case .cancelled: detail = "Cancelled on the Mac"
        case .failed: detail = "The message box in \(name) wasn't found"
        }
        let id = dictation.id, phone = peer.id
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            server.reportLanding(id, result: result, detail: detail, to: phone)
            stdout("LANDED \(result.rawValue): \(detail)")
            if result == .sent, case let .app(bundleID, key, name)? = dictation.target {
                self.answerLater(bundleID: bundleID, key: key, name: name, server: server)
            }
        }
        return (.delivered, "Printed by mpctl")
    }
    func linkServer(_ server: LinkServer, listenerChanged state: LinkServer.ListenerState) {
        stdout("LISTENER \(state)")
        if case .ready = state, server.remoteConfig != nil {
            // Like the Mac app: the list it would tell a phone, sent to any already connected.
            Task { @MainActor in
                let list = await self.refreshRemoteAddresses(server)
                stdout("REMOTE on port \(server.remoteConfig?.port ?? 0): " + (list.isEmpty ? "no addresses" : list.map(\.display).joined(separator: ", ")))
            }
        }
    }
    var remoteList: [RemoteAddress] = []
    func refreshRemoteAddresses(_ server: LinkServer) async -> [RemoteAddress] {
        guard let config = server.remoteConfig else { remoteList = []; return [] }
        let own = NetworkAddresses.current()
        var name: String?
        if let ts = own.first(where: \.isTailscale) { name = await NetworkAddresses.tailscaleName(for: ts.host) }
        remoteList = NetworkAddresses.remoteAddresses(port: config.port, tailscaleName: name)
        server.broadcastRemoteAddresses(remoteList)
        return remoteList
    }
    func remoteAddresses(_ server: LinkServer) -> [RemoteAddress] { remoteList }
    func linkServer(_ server: LinkServer, selectionChanged selection: SendSelection, from peer: PairedPeer) {
        stdout("SELECTION \(selection.target.displayName)\(selection.send ? " + send" : "") from \(peer.name)")
    }
    func linkServerRefreshTargets(_ server: LinkServer) {
        stdout("REFRESH requested")
        server.broadcastTargets(liveTargets(server))
    }
    /// `--quit com.apple.Notes,…`: apps that have quit on this stand-in Mac — not in its list, and a
    /// watch of one is answered as the Mac app answers an app that isn't running (`notOpen`).
    var quitApps: Set<String> { Set((flag("--quit") ?? "").split(separator: ",").map(String.init)) }
    func liveTargets(_ server: LinkServer) -> [LiveTarget] {
        let quit = quitApps
        return allTargets().filter { !quit.contains($0.bundleID) }
    }
    func allTargets() -> [LiveTarget] {
        [LiveTarget(bundleID: "com.anthropic.claudefordesktop", appName: "Claude", icon: demoIcon("com.anthropic.claudefordesktop", 128), lastActive: Date()),
         LiveTarget(bundleID: "com.apple.MobileSMS", appName: "Messages", icon: demoIcon("com.apple.MobileSMS", 128)),
         LiveTarget(bundleID: "com.apple.Terminal", appName: "Terminal", windowTitle: "claude — ~/app", windowKey: "41", icon: demoIcon("com.apple.Terminal", 128)),
         LiveTarget(bundleID: "com.apple.Terminal", appName: "Terminal", windowTitle: "codex — ~/api", windowKey: "42", icon: demoIcon("com.apple.Terminal", 128)),
         LiveTarget(bundleID: "com.apple.Notes", appName: "Notes", icon: demoIcon("com.apple.Notes", 128)),
         // Open, with nowhere to type found: after the line (a phone naming "everyApp" only).
         LiveTarget(bundleID: "com.apple.finder", appName: "Finder", icon: demoIcon("com.apple.finder", 128), canType: false),
         LiveTarget(bundleID: "com.apple.Safari", appName: "Safari", icon: demoIcon("com.apple.Safari", 128), canType: false)]
    }

    // Watching: a drawn demo window per place, a frame each time it changes, with the question
    // it's asking read off the picture by the same on-device reader the Mac app uses.
    var watches: [UUID: Task<Void, Never>] = [:]
    var demos: [String: DemoWindow] = [:]
    var watched: [UUID: DemoWindow] = [:]
    /// When each phone's watch began (a shape within a second of it is the shape ahead).
    var watchStarted: [UUID: Date] = [:]
    /// A stopped watch's grace before its demo window goes back to its own shape (round 3).
    var graces: [UUID: Task<Void, Never>] = [:]
    /// The fitted screen's grace after a watch stops (ScreenFit.swift).
    var screenFitGrace: Task<Void, Never>?
    var prompts: [UUID: WatchPrompt] = [:]
    /// A phone that named "video" gets HEVC: its encoder, and whether it asked for a keyframe.
    var encoders: [UUID: VideoEncoder] = [:]
    var keyframeWanted: Set<UUID> = []
    let lock = NSLock()

    func demo(for target: TargetRef) -> DemoWindow {
        lock.sync {
            let key: String
            if case let .app(bid, wk, _) = target { key = bid + "#" + (wk ?? "") } else { key = "front" }
            if let d = demos[key] { return d }
            let d = DemoWindow()
            // --rounded: a Tahoe window's corners, transparent outside them, and the mask the Mac
            // would send (Nov 9 2026); --rounded-black: black painted outside them, no mask (the
            // Nov 8 2026 look, for the phone's pixel-guess fallback); --reshape: the window takes
            // the shape the phone sends, as the Mac app reshapes a real one.
            // (A screen has no rounded corners; fitted to the phone, it's drawn at that size.)
            let desk = ScreenFitDemo.isDesktop(key)
            if !desk, has("--rounded") || has("--rounded-black") { d.cornerRadius = 52 }
            if !desk, has("--rounded-black") { d.blackCorners = true }
            if desk, let s = ScreenFitDemo.size { d.setSize((s.width, s.height)) }
            let name = target.displayName.components(separatedBy: " — ")
            d.app = name.first ?? "Claude"
            if name.count > 1 { d.title = name[1] } else { d.title = d.app }
            if d.title.hasPrefix("codex") { d.app = "Codex" }
            demos[key] = d
            return d
        }
    }

    func linkServer(_ server: LinkServer, watch target: TargetRef?, from peerID: UUID) {
        watches[peerID]?.cancel()
        watches[peerID] = nil
        guard let asked = target else {
            tones.set(false, for: peerID, server: server); stdout("WATCH stopped")
            screenFitWatchStopped(peerID)
            // As the Mac app does (Nov 8 2026, round 3): a reshaped window keeps its shape through a
            // pause for a grace (`--restore-grace <s>`, 45 as the Mac's); a new watch meanwhile
            // keeps it, the grace running out puts it back. The phone's Done sends `restore` first.
            // (A second stop — the pause, then the link let go — leaves a grace already running.)
            if graces[peerID] == nil, has("--reshape"), let demo = lock.sync({ watched[peerID] }), demo.reshaped {
                let grace = Double(flag("--restore-grace") ?? "") ?? 45
                graces[peerID] = Task {
                    try? await Task.sleep(nanoseconds: UInt64(grace * 1e9))
                    guard !Task.isCancelled else { return }
                    demo.reshape(aspect: nil)
                    stdout("WATCH WINDOW restored after \(Int(grace)) s")
                    self.graces[peerID] = nil
                }
            }
            return
        }
        graces[peerID]?.cancel()
        graces[peerID] = nil
        screenFitGrace?.cancel()
        screenFitGrace = nil
        // Where I'm typing: the demo front window's app (Front.swift), as the Mac app adopts the app in front.
        let target = FrontDemo.resolve(asked)
        stdout("WATCH \(target.displayName)")
        if case let .app(bid, key, _) = target { stdout("WATCH TARGET \(bid)#\(key ?? "")\(asked == .frontApp ? " (front)" : "")") }
        // An app this Mac doesn't have open (an old list on the phone asked for it): said as the
        // Mac app says it.
        if case let .app(bid, _, name) = target, quitApps.contains(bid) {
            let n = name.components(separatedBy: " — ").first ?? name
            stdout("WATCH NOT OPEN \(n)")
            Task { await server.send(.watchState(.unavailable("\(n)\(WatchState.notOpenSuffix)", canReveal: false, notOpen: true)), to: peerID) }
            return
        }
        let demo = self.demo(for: target)
        lock.sync { watched[peerID] = demo; watchStarted[peerID] = Date() }
        // A new watch: the phone starts with no mask, so the first one goes again (Nov 9 2026).
        masksSent[peerID] = nil
        // The app's own name, as the Mac sends it ("Terminal", not "Terminal — claude ~/app").
        let appName = target.displayName.components(separatedBy: " — ").first ?? target.displayName
        let forced = flag("--watch-state")
        watches[peerID] = Task {
            if forced == "permission" { await server.send(.watchState(.needsPermission), to: peerID); return }
            if forced == "unavailable" {
                await server.send(.watchState(.unavailable("\(target.displayName)'s window is minimized", canReveal: true)), to: peerID)
                return
            }
            await server.send(.watchState(.live(appName: appName)), to: peerID)
            // Video to a phone that named it (unless --jpeg: a Mac from before video).
            let video = server.phones(with: WatchVideo.feature).contains(peerID) && !has("--jpeg")
            self.lock.sync { self.encoders[peerID] = nil; self.keyframeWanted.remove(peerID) }
            var n = 0
            var drawn = -1, read = -1
            var prompt: WatchPrompt?
            /// One count for pictures and frames, given out as each goes; the task sending frames.
            let seqs = Counter()
            var sender: Task<Void, Never>?
            defer { sender?.cancel() }
            // --reshape: the shape ahead comes right behind the watch; the Mac app reshapes the
            // window before its first picture, so the first frame waits a moment for it here too
            // (the phone never sees the old shape — Nov 8 2026).
            if has("--reshape") || DesktopWatch.isDesktop(target) { try? await Task.sleep(nanoseconds: 250_000_000) }
            // --rounded: the window's corners, as the Mac reads them off one frame with alpha
            // (Nov 9 2026) — once the shape ahead is in, so they're read at the first frame's size.
            await self.sendMask(server, demo, to: peerID)
            while !Task.isCancelled {
                n += 1
                // A line of the answer every second; the window is looked at thirty times a second
                // and a frame goes whenever it changed (a swipe moves it at display rate).
                if n % 30 == 0 { demo.tick() }
                if has("--busy") { demo.driftStep() }
                let keyframe = self.lock.sync { self.keyframeWanted.remove(peerID) != nil }
                if demo.version != drawn || keyframe, let jpeg = demo.jpeg() {
                    drawn = demo.version
                    let image = demo.image()
                    // The question is read again only when the words changed (a tenth of a second
                    // a read; a swipe at display rate would starve the frames).
                    if let image, demo.wordsVersion != read {
                        read = demo.wordsVersion
                        prompt = await PromptVision.read(image)
                        self.lock.sync { self.prompts[peerID] = prompt }
                        if let prompt { stdout("WATCH PROMPT \(prompt.question ?? "-") → \(prompt.choices.map(\.label).joined(separator: " | ")) (on \(prompt.highlighted.map(String.init) ?? "-"))") }
                    }
                    if video, let image, let pixels = VideoEncoder.pixelBuffer(from: image) {
                        // The encoder is handed the frame and never waited on, as on the Mac: its
                        // bytes come back in order and go out in order (`sender`).
                        var encoder = self.lock.sync { self.encoders[peerID] }
                        if encoder == nil || encoder!.width != image.width & ~1 || encoder!.height != image.height & ~1 {
                            sender?.cancel()
                            encoder = try? VideoEncoder(width: image.width, height: image.height, software: has("--software"))
                            self.lock.sync { self.encoders[peerID] = encoder }
                            let (stream, continuation) = AsyncStream.makeStream(of: (VideoEncoder.Encoded, TimeInterval, UInt64).self, bufferingPolicy: .unbounded)
                            encoder?.onEncoded = { e, took in continuation.yield((e, took, DispatchTime.now().uptimeNanoseconds)) }
                            let (w, h) = (encoder?.width ?? 0, encoder?.height ?? 0)
                            sender = Task {
                                for await (e, took, encodedAt) in stream {
                                    guard !Task.isCancelled else { return }
                                    let frame = WatchVideoFrame(seq: seqs.next(), data: e.data, parameterSets: e.parameterSets, keyframe: e.keyframe,
                                                                width: w, height: h, appName: appName, bundleID: has("--stamp") ? "stamp:\(encodedAt)" : target.bundleID,
                                                                focus: demo.focus, prompt: self.lock.sync { self.prompts[peerID] })
                                    stdout("WATCH VIDEO #\(frame.seq) \(e.data.count / 1024) KB\(e.keyframe ? " key" : "") encoded in \(Int(took * 1000)) ms")
                                    await server.send(.watchVideo(frame), to: peerID)
                                }
                            }
                        }
                        guard let encoder else { stdout("WATCH VIDEO: no encoder"); continue }
                        if keyframe { encoder.requestKeyframe() }
                        if case .dropped = encoder.submit(pixels) { stdout("WATCH VIDEO: the encoder gave up") }
                    } else {
                        let frame = WatchFrame(seq: seqs.next(), jpeg: jpeg, width: demo.width, height: demo.height,
                                               appName: appName, bundleID: target.bundleID, focus: demo.focus, prompt: prompt)
                        await server.send(.watchFrame(frame), to: peerID)
                    }
                }
                try? await Task.sleep(nanoseconds: 33_000_000)
            }
        }
    }

    /// Sound: a test tone through the Mac's own sender, only to a phone that named it and turned it on.
    let tones = ToneServer()
    func linkServer(_ server: LinkServer, watchSound on: Bool, from peerID: UUID) {
        tones.set(on, for: peerID, server: server)
    }

    func linkServer(_ server: LinkServer, watchKeyframeFrom peerID: UUID) {
        stdout("WATCH KEYFRAME asked")
        lock.sync { _ = keyframeWanted.insert(peerID) }
    }

    func linkServer(_ server: LinkServer, watchFit fit: WatchFit, from peerID: UUID) {
        stdout("WATCH FIT \(fit.rawValue)")
        guard let demo = lock.sync({ watched[peerID] }) else { return }
        demo.fit(fit)
        // A new picture size: its corners again (Nov 9 2026).
        Task { await self.sendMask(server, demo, to: peerID) }
    }

    /// Fit to iPhone, or a window taking the view's shape by itself (the demo window keeps its own).
    func linkServer(_ server: LinkServer, watchShape aspect: CGFloat, from peerID: UUID) {
        stdout("WATCH SHAPE \(String(format: "%.2f", aspect))")
        // --reshape: the demo window takes it `--reshape-delay` ms later (500: about when the Mac
        // app's reshaped frames reach a phone — its pipe holds them 0.3–0.9 s for the resize) —
        // at once when it comes with the watch (the shape ahead: the Mac app reshapes before the
        // first picture, so the phone never sees the old shape).
        guard has("--reshape"), let (demo, started) = lock.sync({ watched[peerID].map { ($0, watchStarted[peerID] ?? .distantPast) } }) else { return }
        let ahead = Date().timeIntervalSince(started) < 1
        let delay = Double(flag("--reshape-delay") ?? "") ?? 500
        Task {
            if !ahead, delay > 0 { try? await Task.sleep(nanoseconds: UInt64(delay * 1e6)) }
            demo.reshape(aspect: aspect)
            stdout("WATCH RESHAPED \(demo.width)×\(demo.height)\(ahead ? " (ahead)" : "")")
            // A new picture size: its corners again, as the Mac app sends them (Nov 9 2026).
            await self.sendMask(server, demo, to: peerID)
        }
    }

    /// `--rounded`: the demo window's corners, read off its own alpha the way the Mac reads a
    /// real window's, to a phone that named `windowMask` — once per picture size.
    private var masksSent: [UUID: WatchWindowMask] = [:]
    func sendMask(_ server: LinkServer, _ demo: DemoWindow, to peerID: UUID) async {
        guard server.phones(with: WatchWindowMask.feature).contains(peerID) else { if has("--rounded") { stdout("WATCH MASK not sent: the phone doesn't name \(WatchWindowMask.feature)") }; return }
        guard let mask = demo.mask() else { if has("--rounded") { stdout("WATCH MASK not sent: nothing read off the demo window") }; return }
        guard masksSent[peerID] != mask else { return }
        masksSent[peerID] = mask
        if await server.sendMask(mask, to: peerID) {
            stdout("WATCH MASK \(Int(mask.radius)) px at \(mask.width)×\(mask.height) · \(mask.corners?.count ?? 0) bytes")
        }
    }

    /// Live shapes while the finger drags the window's corner (Nov 9 2026): taken at once, as the
    /// Mac app does (no hold), counted per drag; the final one prints the drag's count.
    var liveShapes: [UUID: (count: Int, since: Date)] = [:]
    func linkServer(_ server: LinkServer, watchShapeLive aspect: CGFloat, final: Bool, from peerID: UUID) {
        let count = lock.sync { () -> Int in
            var c = liveShapes[peerID] ?? (0, Date())
            c.count += 1
            liveShapes[peerID] = final ? nil : c
            return c.count
        }
        if has("--reshape"), let demo = lock.sync({ watched[peerID] }) {
            demo.reshape(aspect: aspect)
            stdout("WATCH SHAPE \(final ? "final" : "live") \(String(format: "%.2f", aspect)) · RESHAPED \(demo.width)×\(demo.height)\(final ? " · \(count) shapes this drag" : "")")
        } else {
            stdout("WATCH SHAPE \(final ? "final" : "live") \(String(format: "%.2f", aspect))\(final ? " · \(count) shapes this drag" : "")")
        }
    }

    /// A Window menu command. Close (Oct 19 2026) closes the demo window as the Mac would: the
    /// frames stop, and a beat later the phone hears the window is closed for good.
    func linkServer(_ server: LinkServer, watchWindow command: WatchWindowCommand, from peerID: UUID) {
        stdout("WATCH WINDOW \(command.rawValue)")
        if command == .restore, has("--reshape") { lock.sync { watched[peerID] }?.reshape(aspect: nil) }
        guard command == .close else { return }
        watches[peerID]?.cancel()
        let name = lock.sync { watched[peerID] }?.app ?? "Claude"
        watches[peerID] = Task {
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            guard !Task.isCancelled else { return }
            stdout("WATCH CLOSED \(name)")
            await server.send(.watchState(.unavailable("That \(name) window is closed", canReveal: false, closed: true)), to: peerID)
        }
    }

    func linkServer(_ server: LinkServer, watchAction action: WatchAction, from peerID: UUID) {
        stdout("WATCH ACTION \(action.rawValue)")
        lock.sync { watched[peerID] }?.apply(action)
    }

    func linkServer(_ server: LinkServer, watchChoose promptID: String, index: Int, from peerID: UUID) {
        let (demo, prompt) = lock.sync { (watched[peerID], prompts[peerID]) }
        guard let demo, let prompt, prompt.id == promptID, let keys = prompt.keys(for: index) else {
            stdout("WATCH CHOOSE \(index) skipped: the window moved on")
            return
        }
        stdout("WATCH CHOOSE \(index) → \(keys)")
        for k in keys {
            switch k {
            case .up: demo.apply(.arrowUp)
            case .down: demo.apply(.arrowDown)
            case .returnKey: demo.apply(.returnKey)
            case .character: break
            }
        }
    }

    func installedApps(_ server: LinkServer) async -> [MacApp] {
        stdout("LIST APPS")
        // Real bundle ids, with this Mac's icons where the app is installed (screenshots look real).
        let apps: [(String, String)] = [("Calendar", "com.apple.iCal"), ("ChatGPT", "com.openai.chat"), ("Claude", "com.anthropic.claudefordesktop"),
                                        ("Cursor", "com.todesktop.230313mzl4w4u92"), ("Ghostty", "com.mitchellh.ghostty"), ("Mail", "com.apple.mail"),
                                        ("Messages", "com.apple.MobileSMS"), ("Notes", "com.apple.Notes"), ("Reminders", "com.apple.reminders"),
                                        ("Safari", "com.apple.Safari"), ("Slack", "com.tinyspeck.slackmacgap"), ("Terminal", "com.apple.Terminal"),
                                        ("TextEdit", "com.apple.TextEdit"), ("Xcode", "com.apple.dt.Xcode")]
        // Only the ones installed here, like the real Mac app.
        return apps.compactMap { app in
            demoIcon(app.1, 64).map { MacApp(bundleID: app.1, name: app.0, icon: $0, running: ["Claude", "Messages", "Terminal", "Notes"].contains(app.0)) }
        }
    }

    func linkServer(_ server: LinkServer, openApp bundleID: String, from peerID: UUID) async -> (Bool, String) {
        stdout("OPEN APP \(bundleID)")
        let name = await installedApps(server).first { $0.bundleID == bundleID }?.name ?? bundleID
        return (true, "\(name) is open on your Mac")
    }

    func linkServer(_ server: LinkServer, watchScroll point: CGPoint, delta: CGVector, from peerID: UUID) {
        scrollSteps += 1
        if has("--verbose") { stdout("WATCH SCROLL at \(String(format: "%.2f, %.2f", point.x, point.y)) by \(String(format: "%.3f", delta.dy))") }
        lock.sync { watched[peerID] }?.scrollBy(delta.dy)
    }

    /// Steps since the last phase, for the line each phase prints (a swipe at display rate is
    /// too many lines to read one by one).
    var scrollSteps = 0
    func linkServer(_ server: LinkServer, watchScrollPhase phase: WatchScrollPhase, at point: CGPoint, from peerID: UUID) {
        stdout("WATCH SCROLL \(phase.rawValue) at \(String(format: "%.2f, %.2f", point.x, point.y)) after \(scrollSteps) steps")
        scrollSteps = 0
    }

    func linkServer(_ server: LinkServer, watchClick point: CGPoint, from peerID: UUID) {
        stdout("WATCH CLICK \(String(format: "%.3f, %.3f", point.x, point.y))")
        lock.sync { watched[peerID] }?.click(point)
    }

    // The pointer, typing and held keys (Oct 19 2026). Moves and drags are counted, not printed one
    // by one (sixty a second); typing is a count of characters, never the words.
    var pointerMoves = 0
    var dragStart: CGPoint?
    func linkServer(_ server: LinkServer, watchMouse e: WatchMouseEvent, from peerID: UUID) {
        let demo = lock.sync { watched[peerID] }
        let mods = e.heldModifiers.map(\.glyph).joined()
        let at = String(format: "%.3f, %.3f", e.x, e.y)
        switch e.kindValue {
        case .move:
            pointerMoves += 1
            demo?.pointer(e.point)
            sendDemoCursor(at: e.point, to: peerID, server: server)
        case .click:
            stdout("WATCH MOUSE click ×\(e.clickCount)\(e.isRight ? " right" : "")\(mods.isEmpty ? "" : " " + mods) at \(at) after \(pointerMoves) moves")
            pointerMoves = 0
            demo?.pointer(e.point)
            demo?.click(e.point)
            sendDemoCursor(at: e.point, to: peerID, server: server)
        case .down:
            stdout("WATCH MOUSE down\(mods.isEmpty ? "" : " " + mods) at \(at) after \(pointerMoves) moves")
            pointerMoves = 0
            dragStart = e.point
            demo?.drag(from: e.point, to: e.point)
        case .drag:
            pointerMoves += 1
            demo?.drag(from: dragStart, to: e.point)
        case .up:
            stdout("WATCH MOUSE up at \(at) after \(pointerMoves) drag moves")
            pointerMoves = 0
            demo?.drag(from: nil, to: e.point)
            dragStart = nil
        case .show, .hide:
            stdout("WATCH MOUSE pointer \(e.kindValue == .show ? "shown" : "hidden")")
            demo?.pointer(e.point, shown: e.kindValue == .show)
            if e.kindValue == .show { Task { @MainActor in self.cursorReader.reset() }; sendDemoCursor(at: e.point, to: peerID, server: server) }
        case nil: break
        }
    }

    /// The demo window's cursor under the pointer, as a Mac's would change (Nov 1 2026,
    /// `MacCursor`): the hand over the traffic lights, the arrow on the title bar, the I-beam over
    /// the text column and the reply field, the resize arrows at the side edges.
    /// (The system's cursors have no pictures until AppKit is up.)
    @MainActor lazy var cursorReader: MacCursorReader = { _ = NSApplication.shared; return MacCursorReader() }()
    func sendDemoCursor(at p: CGPoint, to peerID: UUID, server: LinkServer) {
        Task { @MainActor in
            let cursor: NSCursor
            let name: String
            if p.y < 0.05 { (cursor, name) = p.x < 0.08 ? (.pointingHand, "pointing hand") : (.arrow, "arrow") }
            else if p.x < 0.012 || p.x > 0.988 { (cursor, name) = (.resizeLeftRight, "resize") }
            else if (0.2...0.8).contains(p.x) { (cursor, name) = (.iBeam, "I-beam") }
            else { (cursor, name) = (.arrow, "arrow") }
            guard let c = self.cursorReader.changed(cursor) else { return }
            if await server.sendCursor(c, to: peerID) { stdout("WATCH CURSOR \(name) \(c.png.count) bytes") }
        }
    }

    func linkServer(_ server: LinkServer, watchType t: WatchTyping, from peerID: UUID) {
        stdout("WATCH TYPE \(t.text.count) characters, \(t.delete) deleted\(t.text.contains("\n") ? ", a return" : "")")
        lock.sync { watched[peerID] }?.typed(t)
    }

    func linkServer(_ server: LinkServer, watchKey k: WatchKey, from peerID: UUID) {
        stdout("WATCH KEY \(k.glyph) pressed")
    }

    func linkServer(_ server: LinkServer, watchKeyState k: WatchKey, down: Bool, from peerID: UUID) {
        stdout("WATCH KEY \(k.glyph) \(down ? "down" : "up")")
        lock.sync { watched[peerID] }?.held(k.glyph, down: down)
    }
}

/// A count given out in order from any thread.
final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var n = 0
    func next() -> Int { lock.lock(); defer { lock.unlock() }; n += 1; return n }
}

/// An installed app's icon as PNG (nil when it isn't installed here).
func demoIcon(_ bundleID: String, _ px: Int) -> Data? {
    guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return nil }
    let image = NSWorkspace.shared.icon(forFile: url.path)
    guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4,
                                     hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
    rep.size = NSSize(width: px, height: px)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    image.draw(in: NSRect(x: 0, y: 0, width: px, height: px), from: .zero, operation: .copy, fraction: 1)
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])
}

// MARK: phone

@MainActor
final class PhoneDelegate: LinkClientDelegate {
    func linkClient(_ client: LinkClient, clipboard: ClipboardItem?, detail: String) {
        var what = "none"
        if let t = clipboard?.text { what = "text \(t.count) chars" } else if let i = clipboard?.image { what = "image \(i.count) bytes" }
        stdout("CLIPBOARD \(what) — \(detail)")
    }
    var attachmentsHeard = 0
    func linkClient(_ client: LinkClient, attachmentLanded id: UUID, ok: Bool, detail: String) {
        attachmentsHeard += 1
        stdout("ATTACHMENT \(ok ? "ok" : "failed") — \(detail)")
    }
    func linkClient(_ client: LinkClient, needsYou: [NeedsYou]) {
        stdout("NEEDS YOU \(needsYou.count)" + needsYou.map { " \($0.bundleID)#\($0.windowKey)\($0.asking ? " asking" : "")" }.joined())
    }
    func linkClient(_ client: LinkClient, stateChanged state: LinkClient.State) { stdout("STATE \(state)") }
    func linkClient(_ client: LinkClient, discovered macs: [DiscoveredMac]) {
        for m in macs { stdout("FOUND \(m.name) id=\(m.macID?.uuidString ?? "?")\(m.isPeerToPeer ? " (peer-to-peer)" : "")") }
    }
    func linkClient(_ client: LinkClient, unpairedBy macID: UUID) { stdout("UNPAIRED by Mac") }
    func linkClient(_ client: LinkClient, landed id: UUID, result: LandingResult, detail: String) {
        stdout("LANDED on Mac: \(result.rawValue) — \(detail)")
    }
    func linkClient(_ client: LinkClient, targets: [LiveTarget], macID: UUID) {
        stdout("TARGETS \(targets.map(\.title).joined(separator: " | "))")
    }
    func linkClient(_ client: LinkClient, selectionChanged selection: SendSelection, macID: UUID) {
        stdout("SELECTION from Mac: \(selection.target.displayName)\(selection.send ? " + send" : "")")
    }
    var appsHeard = 0
    func linkClient(_ client: LinkClient, installedApps: [MacApp]) {
        appsHeard = installedApps.count
        let kb = installedApps.compactMap(\.icon).reduce(0) { $0 + $1.count } / 1024
        stdout("APPS \(installedApps.count) (\(kb) KB of icons): " + installedApps.prefix(12).map { $0.name + ($0.running ? "*" : "") }.joined(separator: ", "))
    }
    func linkClient(_ client: LinkClient, appOpened bundleID: String, ok: Bool, detail: String) {
        stdout("OPENED \(ok ? "ok" : "failed"): \(detail)")
    }
    func linkClient(_ client: LinkClient, remoteAddresses: [RemoteAddress], macID: UUID) {
        stdout("REMOTE ADDRESSES \(remoteAddresses.count): " + remoteAddresses.map { "\($0.display) (\($0.source.rawValue))" }.joined(separator: ", "))
    }
    var paths: [String] = []
    func linkClient(_ client: LinkClient, pathChanged remote: Bool) {
        paths.append(remote ? "remote" : "local")
        stdout("PATH \(remote ? "remote (away from home)" : "local (back home)")")
    }
    var frames = 0
    /// Frames decoded (the probe's frames a second), keyframes asked for, and each stamped frame's
    /// time from its encoding on the "Mac" to here (serve --stamp; one machine, one clock).
    var decoded = 0
    var keyframeAsks = 0
    var deliveryMs: [Double] = []
    /// Bytes of pictures or frames received (bandwidth, printed at the end).
    var bytes = 0
    /// When each picture or frame came, for the peak frames-a-second at the end.
    var frameTimes: [Date] = []
    var peakPerSecond: Int {
        var best = 0
        for (i, t) in frameTimes.enumerated() {
            let n = frameTimes[i...].prefix { $0.timeIntervalSince(t) < 1 }.count
            best = max(best, n)
        }
        return best
    }
    /// Timing (numbers only): when the watch was asked for, the last picture, and the last action.
    var watchAsked: Date?
    var lastFrame: Date?
    var lastAction: Date?
    func linkClient(_ client: LinkClient, watchState: WatchState) { stdout("WATCH STATE \(watchState)") }

    private func timing() -> String {
        let now = Date()
        var timing = ""
        if let a = lastAction { timing += " \(Int(now.timeIntervalSince(a) * 1000)) ms after the action"; lastAction = nil }
        else if let l = lastFrame { timing += " +\(Int(now.timeIntervalSince(l) * 1000)) ms" }
        else if let w = watchAsked { timing += " \(Int(now.timeIntervalSince(w) * 1000)) ms after asking" }
        lastFrame = now
        return timing
    }

    func linkClient(_ client: LinkClient, watchFrame: WatchFrame) {
        frames += 1
        bytes += watchFrame.jpeg.count
        frameTimes.append(Date())
        stdout("WATCH FRAME #\(watchFrame.seq) \(watchFrame.width)x\(watchFrame.height) \(watchFrame.jpeg.count / 1024) KB\(watchFrame.focus.map { " focus \($0)" } ?? "")\(timing())")
        if let dir = flag("--save") {
            let url = URL(fileURLWithPath: (dir as NSString).expandingTildeInPath).appendingPathComponent("frame-\(watchFrame.seq).jpg")
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? watchFrame.jpeg.write(to: url)
        }
    }

    /// `--type-each` (Nov 10 2026): each character's time from being sent to the first decoded
    /// frame that differs from the one on screen when it went — the input-to-picture latency as
    /// the phone would see it (a frame sent before the Mac redrew doesn't count).
    var lastSample: [UInt32]?
    var probeBaseline: [UInt32]?
    var probeSent: Date?
    var probeMs: [Int] = []
    var probeMissed = 0
    /// `--changes <period>`: a window that changes on the wall clock's multiples of `period` (the
    /// latency probe app) — each decoded frame that differs from the last, and how long after the
    /// change it came.
    var changesPeriod: Double?
    var changesMs: [Int] = []
    func startProbe() {
        if probeSent != nil { probeMissed += 1 }
        probeBaseline = lastSample
        probeSent = Date()
    }
    private func probe(_ pixels: CVPixelBuffer) {
        CVPixelBufferLockBaseAddress(pixels, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pixels, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(pixels) else { return }
        let sample = WatchChange.sample(base: UnsafeRawPointer(base), width: CVPixelBufferGetWidth(pixels), height: CVPixelBufferGetHeight(pixels),
                                        bytesPerRow: CVPixelBufferGetBytesPerRow(pixels), bytesPerPixel: 4, step: 2)
        if let period = changesPeriod, let last = lastSample, WatchChange.changedShare(last, sample, tolerance: 40) > 0 {
            let now = Date().timeIntervalSince1970
            changesMs.append(Int((now - floor(now / period) * period) * 1000))
        }
        lastSample = sample
        guard let sent = probeSent else { return }
        if let b = probeBaseline, WatchChange.changedShare(b, sample, tolerance: 40) == 0 { return }
        probeMs.append(Int(Date().timeIntervalSince(sent) * 1000))
        probeSent = nil
    }

    /// Video, decoded here like the phone does (the same decoder); a frame that can't be decoded
    /// asks for a keyframe and the ones until it comes are dropped.
    let decoder = VideoDecoder()
    var newestVideo = 0
    var waitingForKeyframe = true
    func linkClient(_ client: LinkClient, watchVideo f: WatchVideoFrame) {
        frames += 1
        bytes += f.data.count
        if !f.isWordsOnly { frameTimes.append(Date()) }
        let t = timing()
        if let b = f.bundleID, b.hasPrefix("stamp:"), let ns = UInt64(b.dropFirst(6)) {
            deliveryMs.append(Double(DispatchTime.now().uptimeNanoseconds &- ns) / 1e6)
        }
        if f.isWordsOnly {
            // Words count in the sequence, as on the phone (Watcher.received): the next frame follows them.
            if !waitingForKeyframe { newestVideo = f.seq }
            stdout("WATCH VIDEO #\(f.seq) words only\(f.prompt.map { " prompt \($0.choices.count) answers" } ?? "")\(t)")
            return
        }
        guard WatchVideoFrame.canDecode(seq: f.seq, keyframe: f.keyframe, newest: newestVideo, waitingForKeyframe: waitingForKeyframe) else {
            stdout("WATCH VIDEO #\(f.seq) dropped (waiting for a keyframe)")
            if !waitingForKeyframe { waitingForKeyframe = true; keyframeAsks += 1; client.watchKeyframe() }
            return
        }
        let t0 = Date()
        do {
            let pixels = try decoder.decode(f)
            newestVideo = f.seq
            waitingForKeyframe = false
            probe(pixels)
            decoded += 1
            client.watchSeen(f.seq)
            if !quietFrames { stdout("WATCH VIDEO #\(f.seq) \(f.width)x\(f.height) \(f.data.count / 1024) KB\(f.keyframe ? " key" : "") decoded in \(Int(Date().timeIntervalSince(t0) * 1000)) ms\(f.focus.map { " focus \($0)" } ?? "")\(t)") }
            if let dir = flag("--save"), let image = VideoDecoder.image(pixels) {
                let url = URL(fileURLWithPath: (dir as NSString).expandingTildeInPath).appendingPathComponent("frame-\(f.seq).png")
                try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                let rep = NSBitmapImageRep(cgImage: image)
                try? rep.representation(using: .png, properties: [:])?.write(to: url)
            }
        } catch {
            stdout("WATCH VIDEO #\(f.seq) failed to decode (\(error)) — asking for a keyframe")
            waitingForKeyframe = true
            keyframeAsks += 1
            client.watchKeyframe()
        }
    }
}

/// The client's delegate is weak; keep ours alive for the whole run.
nonisolated(unsafe) var keepDelegate: PhoneDelegate?

@MainActor
func makeClient() -> (LinkClient, PhoneDelegate) {
    let dir = stateDir("phone")
    let client = LinkClient(identity: identity("phone", name: flag("--name") ?? "mpctl phone"),
                            store: FilePairingStore(url: dir.appendingPathComponent("pairings.json")),
                            appVersion: "0.0-mpctl", osDescription: ProcessInfo.processInfo.operatingSystemVersionString)
    let d = PhoneDelegate()
    keepDelegate = d
    client.delegate = d
    if has("--verbose") { client.log = DiagnosticLog(url: nil) }
    // --features attention,attention-cloud: what this "phone" says it understands in its hello.
    if let f = flag("--features") { client.features = f.split(separator: ",").map(String.init) }
    // A phone that keeps the Mac's remote addresses says so; --no-bonjour stands in for a network
    // where Bonjour finds nothing; --dial keeps a typed address with the pairing, as Settings does.
    if !client.features.contains(RemoteAccess.feature) { client.features.append(RemoteAccess.feature) }
    if has("--no-bonjour") { client.browsesBonjour = false }
    if has("--no-lane") { client.laneEnabled = false }
    if has("--datagrams") { client.datagramsEnabled = true }
    if has("--no-datagrams") { client.datagramsEnabled = false }
    if let a = flag("--away-after").flatMap(Double.init) { client.awayAfter = a }
    if let text = flag("--dial") {
        guard let addr = RemoteAddressRule.parse(text) else { stdout("bad --dial address: \(text)"); exit(2) }
        guard let mac = client.activeMac else { stdout("--dial needs a paired Mac (pair first)"); exit(2) }
        client.setTypedAddress(addr, for: mac.id)
        stdout("DIAL \(addr.display) kept for \(mac.name)")
        // --only-dial: that address and no other (the lossy relay's), and don't take the Mac's list.
        if has("--only-dial"), var peer = client.store.peers().first(where: { $0.id == mac.id }) {
            peer.remoteAddresses = peer.remoteAddresses.filter { $0.source == .typed }
            client.store.update(peer)
            client.features.removeAll { $0 == RemoteAccess.feature }
        }
    }
    return (client, d)
}

@MainActor
func run() async -> Int32 {
    guard let command = args.first else {
        stdout("usage: mpctl serve|pair <url>|pair-code|send <text>|browse|unpair|cleanup-eval")
        return 2
    }
    switch command {
    case "serve":
        let dir = stateDir("mac")
        let server = LinkServer(identity: identity("mac", name: flag("--name") ?? Host.current().localizedName ?? "mpctl Mac"),
                                store: FilePairingStore(url: dir.appendingPathComponent("pairings.json")),
                                appVersion: "0.0-mpctl", seenIDsURL: dir.appendingPathComponent("seen.json"))
        let d = ServeDelegate()
        server.delegate = d
        if has("--verbose") { server.log = DiagnosticLog(url: nil) }
        if has("--remote") {
            let port = flag("--port").flatMap(UInt16.init) ?? RemoteAddressRule.defaultPort
            server.setRemote(RemoteConfig(port: port))
        }
        // What this "Mac" can do beyond the first version (the welcome names it). --jpeg: a Mac from before.
        server.macFeatures = has("--jpeg") ? [] : [WatchVideo.feature, WatchVideo.fitFeature, WatchScroll.feature, WatchRightClick.feature, WatchKey.feature, WatchShape.feature, WatchShape.aheadFeature, WatchWindowCommand.feature,
                                                         ClipboardItem.feature, AttachmentChunk.feature, SaveToDownloads.feature, MacSound.feature,
                                                         WatchMouse.feature, WatchTyping.feature, WatchKeyHold.feature]
        // The video lane (pictures on their own connection away from home): --no-lane is a Mac from before.
        if has("--no-lane") { server.laneEnabled = false }
        // Video datagrams (VideoDatagrams.swift): off unless --datagrams (or the defaults key).
        if has("--datagrams") { server.datagramsEnabled = true }
        if has("--no-datagrams") { server.datagramsEnabled = false }
        server.macFeatures.append(MacPermissions.feature)
        if !has("--no-seen") { server.macFeatures.append(WatchVideo.seenFeature) }
        // The desktop picture (Wallpaper.swift): the demo gradient, or --wallpaper's image.
        server.macFeatures.append(MacWallpaper.feature)
        server.macFeatures.append(MacCursor.feature)
        // The window's corners as a mask (Nov 9 2026): --rounded sends the demo's.
        server.macFeatures.append(WatchWindowMask.feature)
        // Undo the last paste (Undo.swift): answers as the Mac does, presses nothing.
        if !has("--no-undo") { server.macFeatures.append(UndoPaste.feature) }
        // Type as I speak (LiveDemo.swift): counts of what it would type; --no-live is a Mac from before.
        if !has("--no-live") { server.macFeatures.append(LiveTyping.feature) }
        if !has("--no-alert-answer") { server.macFeatures.append(AlertAnswers.feature) }
        if !has("--no-alerts") { server.macFeatures.append(MacAlerts.feature) }
        // Live shapes while the finger drags the window's corner (Nov 9 2026): --no-live-shape is
        // a Mac from before (one `watchShape` on release).
        if !has("--no-live-shape"), !has("--jpeg") { server.macFeatures.append(WatchShape.liveFeature) }
        if !has("--no-alerts"), !has("--no-chat-answers") { server.macFeatures.append(ChatAnswers.feature) }
        if !has("--jpeg") { server.macFeatures += MacReachDemo.features }
        if let port = flag("--wake-port").flatMap(UInt16.init) { MacReachDemo.listenForWake(port: port) }
        // --no-input: a Mac from before the pointer, typing and held keys (the phone shows no trackpad or keyboard page).
        if has("--no-input") { server.macFeatures.removeAll { [WatchMouse.feature, WatchTyping.feature, WatchKeyHold.feature].contains($0) } }
        if !has("--jpeg"), !has("--no-volume") { server.macFeatures.append(MacVolume.feature) }
        // What's in front on the Mac (Front.swift): --no-front is a Mac from before.
        if !has("--jpeg"), !has("--no-front") { server.macFeatures.append(FrontWindow.feature); FrontDemo.start(server) }
        // The Whole Screen fitted to the phone (ScreenFit.swift): --no-screen-fit is a Mac from before.
        if !has("--jpeg"), !has("--no-screen-fit") { server.macFeatures.append(FittedScreen.feature) }
        // Keep Awake (KeepAwakeDemo.swift): a made-up state, AWAKE on/off printed.
        if !has("--jpeg"), !has("--no-awake") { server.macFeatures.append(KeepAwakeStatus.feature) }
        server.start()
        let invite = server.makeInvite()
        stdout("PAIR URL \(invite.url.absoluteString)")
        stdout("Paired phones: \(server.store.peers().map(\.name))")
        if has("--commands") {
            // Type "select <bundleID|clipboard|front> [send]" to change the choice "on the Mac".
            Task.detached {
                while let line = readLine() {
                    let parts = line.split(separator: " ").map(String.init)
                    guard parts.first == "select", parts.count > 1 else { continue }
                    let send = parts.contains("send")
                    let live = await MainActor.run { d.liveTargets(server) }
                    let name = live.first { $0.bundleID == parts[1] }?.title ?? parts[1]
                    let target: TargetRef = parts[1] == "clipboard" ? .clipboard : parts[1] == "front" ? .frontApp
                        : .app(bundleID: parts[1], windowKey: nil, name: name)
                    server.broadcastSelection(SendSelection(target: target, send: send))
                    stdout("SENT SELECTION \(target.displayName)\(send ? " + send" : "")")
                }
            }
        }
        while true { try? await Task.sleep(nanoseconds: 3_600_000_000_000) }

    case "browse":
        let (client, _) = makeClient()
        client.start()
        try? await Task.sleep(nanoseconds: UInt64((Double(flag("--seconds") ?? "4") ?? 4) * 1e9))
        if client.discoveredMacs.isEmpty { stdout("No Macs found"); return 1 }
        return 0

    case "pair":
        guard args.count > 1, let invite = PairingInvite(string: args[1]) else { stdout("bad pairing URL"); return 2 }
        let (client, _) = makeClient()
        do {
            let t0 = Date()
            let peer = try await client.pair(invite: invite)
            stdout("PAIRED with \(peer.name) in \(String(format: "%.2f", Date().timeIntervalSince(t0)))s")
            return 0
        } catch {
            stdout("PAIR FAILED: \(error)")
            return 1
        }

    case "pair-code":
        let (client, _) = makeClient()
        client.start()
        var mac: DiscoveredMac?
        for _ in 0..<40 where mac == nil {
            mac = client.discoveredMacs.first { m in flag("--mac").map { m.name == $0 } ?? true }
            if mac == nil { try? await Task.sleep(nanoseconds: 250_000_000) }
        }
        guard let mac else { stdout("No Mac found"); return 1 }
        do {
            let peer = try await client.pairWithCode(mac) { code in stdout("CODE ON PHONE: \(code) — approve it on the Mac") }
            stdout("PAIRED with \(peer.name)")
            return 0
        } catch {
            stdout("PAIR FAILED: \(error)")
            return 1
        }

    case "send":
        guard args.count > 1 else { stdout("usage: mpctl send <text>"); return 2 }
        let (client, _) = makeClient()
        client.start()
        let count = Int(flag("--count") ?? "1") ?? 1
        var failures = 0
        // --target <bundleID|clipboard|front> [--send] [--window <key>]: route like the phone does.
        func routed(_ d: Dictation) -> Dictation {
            guard let t = flag("--target") else { return d }
            var d = d
            switch t {
            case "clipboard": d.target = .clipboard
            case "front": d.target = .frontApp
            default: d.target = .app(bundleID: t, windowKey: flag("--window"), name: t)
            }
            d.send = has("--send")
            return d
        }
        var d = routed(Dictation(raw: args[1], sourceDevice: "mpctl"))
        for i in 0..<count {
            if !has("--resend") || i == 0 { if i > 0 { d = routed(Dictation(raw: "\(args[1]) #\(i + 1)", sourceDevice: "mpctl")) } }
            let t0 = Date()
            do {
                let ack = try await client.send(d, delayed: has("--delayed"))
                stdout("ACK \(ack.outcome.rawValue) \(ack.detail ?? "") in \(Int(Date().timeIntervalSince(t0) * 1000))ms")
            } catch {
                failures += 1
                stdout("SEND FAILED: \(error)")
            }
        }
        // --landing: stay connected long enough to hear where it landed.
        if has("--landing") { try? await Task.sleep(nanoseconds: 3_000_000_000) }
        client.stop()
        return failures == 0 ? 0 : 1

    case "targets", "select":
        // mpctl targets            — print the Mac's open apps
        // mpctl select <bundleID|clipboard|front> [--send]  — set the shared choice (sent on connect)
        let (client, _) = makeClient()
        var sel: SendSelection?
        if command == "select", args.count > 1 {
            switch args[1] {
            case "clipboard": sel = SendSelection(target: .clipboard)
            case "front": sel = SendSelection(target: .frontApp, send: has("--send"))
            default: sel = SendSelection(target: .app(bundleID: args[1], windowKey: flag("--window"), name: args[1]), send: has("--send"))
            }
            let chosen = sel
            client.selectionProvider = { chosen }
        }
        client.start()
        do { try await client.connect() } catch { stdout("CONNECT FAILED: \(error)"); return 1 }
        if command == "targets" { client.refreshTargets() }
        try? await Task.sleep(nanoseconds: UInt64((Double(flag("--seconds") ?? "1.5") ?? 1.5) * 1e9))
        client.stop()
        return 0

    case "clip-get":
        let (client, _) = makeClient()
        client.start()
        do { try await client.connect() } catch { stdout("CONNECT FAILED: \(error)"); return 1 }
        client.requestClipboard()
        try? await Task.sleep(nanoseconds: 3_000_000_000)
        client.stop()
        return 0

    case "put-file":
        // mpctl put-file <path> [--downloads] [--target <bundleID|clipboard|front>]: a photo or file
        // as the phone sends it — into that place's chat, or (--downloads, or a place with no chat:
        // the clipboard, Finder, the whole screen) into the Mac's Downloads.
        guard args.count > 1, let data = try? Data(contentsOf: URL(fileURLWithPath: (args[1] as NSString).expandingTildeInPath)) else {
            stdout("usage: mpctl put-file <path> [--downloads] [--target …]"); return 2
        }
        let (client, d) = makeClient()
        client.start()
        do { try await client.connect() } catch { stdout("CONNECT FAILED: \(error)"); return 1 }
        let target: TargetRef
        switch flag("--target") ?? "clipboard" {
        case "clipboard": target = .clipboard
        case "front": target = .frontApp
        case let bid: target = .app(bundleID: bid, windowKey: nil, name: bid)
        }
        let downloads = client.canSaveToDownloads && (has("--downloads") || SaveToDownloads.isDefault(for: target))
        let name = (args[1] as NSString).lastPathComponent
        let kind = ["png", "jpg", "jpeg", "heic", "gif"].contains((name as NSString).pathExtension.lowercased()) ? "image" : "file"
        guard client.sendAttachment(data, filename: name, kind: kind, target: target, downloads: downloads) != nil else {
            stdout("PUT FAILED: too big, or the Mac doesn't take files"); client.stop(); return 1
        }
        stdout("PUT \(data.count) bytes\(downloads ? " → Downloads" : " → \(target.displayName)")")
        for _ in 0..<40 where d.attachmentsHeard == 0 { try? await Task.sleep(nanoseconds: 250_000_000) }
        client.stop()
        return d.attachmentsHeard > 0 ? 0 : 1

    case "listen":
        // mpctl listen [--seconds 60] --features needsYou,attention: stay connected, print what comes.
        let (client, _) = makeClient()
        client.start()
        do { try await client.connect() } catch { stdout("CONNECT FAILED: \(error)"); return 1 }
        stdout("LISTENING")
        try? await Task.sleep(nanoseconds: UInt64((Double(flag("--seconds") ?? "60") ?? 60) * 1e9))
        client.stop()
        return 0

    case "demo-window":
        // mpctl demo-window <out.png>: the drawn Claude Code window, finished, as a PNG.
        guard args.count > 1 else { stdout("usage: mpctl demo-window <out.png>"); return 2 }
        let demo = DemoWindow()
        demo.finish()
        guard let data = demo.png() else { return 1 }
        try? data.write(to: URL(fileURLWithPath: args[1]))
        stdout("wrote \(args[1])")
        return 0

    case "control":
        // mpctl control volumeUp|mute|playPause|… — a Mac Controls key, and the Mac's answer.
        let (client, _) = makeClient()
        client.start()
        do { try await client.connect() } catch { stdout("CONNECT FAILED: \(error)"); return 1 }
        guard let c = args.dropFirst().first.flatMap(MacControl.init(rawValue:)) else {
            stdout("usage: mpctl control " + MacControl.allCases.map(\.rawValue).joined(separator: "|")); return 2
        }
        if !client.macControl(c) { stdout("this Mac doesn't name \(MacControl.feature)"); return 1 }
        try? await Task.sleep(nanoseconds: 1_000_000_000)
        client.stop()
        return 0

    case "awake":
        // mpctl awake on|off|displays-on|displays-off|timer <minutes>|restore — Keep Awake as the phone asks.
        let (client, _) = makeClient()
        if !client.features.contains(KeepAwakeStatus.feature) { client.features.append(KeepAwakeStatus.feature) }
        client.start()
        do { try await client.connect() } catch { stdout("CONNECT FAILED: \(error)"); return 1 }
        let words = Array(args.dropFirst())
        let request: KeepAwakeRequest?
        switch words.first {
        case "on": request = KeepAwakeRequest(.on)
        case "off": request = KeepAwakeRequest(.off)
        case "displays-on": request = KeepAwakeRequest(.displaysOn)
        case "displays-off": request = KeepAwakeRequest(.displaysOff)
        case "restore": request = KeepAwakeRequest(.restoreSleep)
        case "timer": request = KeepAwakeRequest(.timer, minutes: words.dropFirst().first.flatMap(Int.init) ?? 60)
        case nil, "status": request = nil
        default: stdout("usage: mpctl awake on|off|displays-on|displays-off|timer <minutes>|restore|status"); return 2
        }
        try? await Task.sleep(nanoseconds: 600_000_000)
        if let request, !client.keepAwake(request) { stdout("this Mac doesn't name \(KeepAwakeStatus.feature)"); return 1 }
        try? await Task.sleep(nanoseconds: 1_200_000_000)
        client.stop()
        return 0

    case "apps", "open":
        let (client, d) = makeClient()
        client.start()
        do { try await client.connect() } catch { stdout("CONNECT FAILED: \(error)"); return 1 }
        if command == "apps" { client.listApps() } else if args.count > 1 { client.openApp(args[1]) }
        try? await Task.sleep(nanoseconds: UInt64((Double(flag("--seconds") ?? "4") ?? 4) * 1e9))
        client.stop()
        return command == "apps" ? (d.appsHeard > 0 ? 0 : 1) : 0

    case "watch":
        let (client, d) = makeClient()
        let t0 = Date()
        client.start()
        do { try await client.connect() } catch { stdout("CONNECT FAILED: \(error)"); return 1 }
        stdout("CONNECTED in \(Int(Date().timeIntervalSince(t0) * 1000)) ms")
        let target: TargetRef
        switch flag("--target") ?? "front" {
        case "front": target = .frontApp
        case "clipboard": target = .clipboard
        case "screen": target = DesktopWatch.target
        case let bid: target = .app(bundleID: bid, windowKey: flag("--window"), name: bid)
        }
        d.watchAsked = Date()
        client.watch(target)
        // --screen-fit 669x951: the Whole Screen at that view's shape, as the phone's Fit to iPhone
        // asks (ScreenFit.swift); given back before the watch ends.
        let screenFit = flag("--screen-fit")?.split(separator: "x").compactMap { Double($0) }
        if let v = screenFit, v.count == 2 { stdout("SCREEN FIT asked: \(client.screenFit(FittedScreenRequest(on: true, width: v[0], height: v[1])))") }
        if client.macFeatures.contains(WatchVideo.feature) { client.watchKeyframe() }
        let seconds = Double(flag("--seconds") ?? "6") ?? 6
        // --sound: Sound on, as the phone's toggle does (to a Mac that names it), and the tone measured.
        var listener: SoundListener?
        if has("--sound") {
            let l = SoundListener(remote: client.isRemote && !has("--sound-home"))
            client.onMacAudio = { l.receive($0) }
            l.start()
            listener = l
            stdout("SOUND asked: \(client.watchSound(true))")
        }
        if let fit = flag("--fit").flatMap(WatchFit.init(rawValue:)) {
            try? await Task.sleep(nanoseconds: UInt64(seconds / 3 * 1e9))
            stdout("FIT \(fit.rawValue) sent: \(client.watchFit(fit))")
            d.lastAction = Date()
            try? await Task.sleep(nanoseconds: UInt64(seconds * 2 / 3 * 1e9))
        } else if has("--keyframe") {
            try? await Task.sleep(nanoseconds: UInt64(seconds / 2 * 1e9))
            stdout("KEYFRAME asked: \(client.watchKeyframe())")
            d.lastAction = Date()
            try? await Task.sleep(nanoseconds: UInt64(seconds / 2 * 1e9))
        } else if let dy = flag("--swipe").flatMap(Double.init) {
            // A swipe in the middle of the window as the phone sends it: the finger lands, ten
            // steps a display frame apart (dy: content dragged down, as a fraction of the window),
            // lifts, then the coast after a flick (--flick, points a second; 0 = none) — to a Mac
            // that takes the phases; to one from before, the steps alone.
            try? await Task.sleep(nanoseconds: UInt64(seconds / 2 * 1e9))
            let at = CGPoint(x: 0.5, y: 0.5)
            let phased = client.macFeatures.contains(WatchScroll.feature)
            stdout("SWIPE \(dy)\(phased ? " as a gesture" : " as bare steps")")
            d.lastAction = Date()
            if phased { client.watchScrollPhase(.began, at: at) }
            for _ in 0..<10 { client.watchScroll(at: at, by: CGVector(dx: 0, dy: dy / 10)); try? await Task.sleep(nanoseconds: 16_000_000) }
            if phased {
                client.watchScrollPhase(.ended, at: at)
                // A picture about 800 points tall, as the phone shows it.
                if var m = ScrollMomentum(velocity: CGVector(dx: 0, dy: (Double(flag("--flick") ?? "1500") ?? 1500) * (dy < 0 ? -1 : 1))) {
                    client.watchScrollPhase(.momentumBegan, at: at)
                    var steps = 0
                    while let step = m.step(dt: 1 / ScrollMomentum.tickRate) {
                        client.watchScroll(at: at, by: CGVector(dx: 0, dy: step.dy / 800))
                        steps += 1
                        try? await Task.sleep(nanoseconds: 16_000_000)
                    }
                    client.watchScrollPhase(.momentumEnded, at: at)
                    stdout("COAST \(steps) steps")
                }
            }
            try? await Task.sleep(nanoseconds: UInt64(seconds / 2 * 1e9))
        } else if let a = flag("--action").flatMap(WatchAction.init(rawValue:)) {
            try? await Task.sleep(nanoseconds: UInt64(seconds / 2 * 1e9))
            stdout("ACTION \(a.rawValue)")
            d.lastAction = Date()
            client.watchAction(a)
            try? await Task.sleep(nanoseconds: UInt64(seconds / 2 * 1e9))
        } else if let period = flag("--changes").flatMap(Double.init) {
            // A window that changes by itself every `period` s on the wall clock (the latency probe):
            // how many of its changes reached here, and each one's delay. --poke-every S sends the
            // pointer shown / hidden that often (input that moves nothing on the Mac), so the window
            // counts as touched.
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            d.changesPeriod = period
            let start = Date()
            let poke = flag("--poke-every").flatMap(Double.init)
            var shown = false
            while Date().timeIntervalSince(start) < seconds {
                if let poke {
                    shown.toggle()
                    client.watchMouse(WatchMouseEvent(shown ? .show : .hide, at: CGPoint(x: 0.5, y: 0.5)))
                    try? await Task.sleep(nanoseconds: UInt64(poke * 1e9))
                } else {
                    try? await Task.sleep(nanoseconds: 200_000_000)
                }
            }
            d.changesPeriod = nil
            let ms = d.changesMs.sorted()
            let expected = Int(seconds / period)
            if ms.isEmpty { stdout("CHANGES none seen") } else {
                stdout("CHANGES \(ms.count) of ~\(expected) seen\(poke.map { " (poked every \($0) s)" } ?? " (no input)") · delay median \(ms[ms.count / 2]) ms · slowest tenth \(ms[min(ms.count - 1, ms.count * 9 / 10)]) ms · max \(ms.last!) ms")
                stdout("CHANGES all: \(d.changesMs.map(String.init).joined(separator: " "))")
            }
        } else if let text = flag("--type-each") {
            // One character at a time (--every seconds apart), each timed to the first frame that
            // shows a change: median and slowest tenth, and how many never showed before the next.
            let every = Double(flag("--every") ?? "0.4") ?? 0.4
            try? await Task.sleep(nanoseconds: UInt64(seconds / 3 * 1e9))
            for ch in text {
                d.startProbe()
                client.watchType(WatchTyping(delete: 0, text: String(ch)))
                try? await Task.sleep(nanoseconds: UInt64(every * 1e9))
            }
            try? await Task.sleep(nanoseconds: 600_000_000)
            if d.probeSent != nil { d.probeMissed += 1; d.probeSent = nil }
            let ms = d.probeMs.sorted()
            if ms.isEmpty { stdout("TYPE-EACH nothing showed (\(d.probeMissed) missed)") } else {
                stdout("TYPE-EACH \(ms.count) of \(text.count) showed · median \(ms[ms.count / 2]) ms · slowest tenth \(ms[min(ms.count - 1, ms.count * 9 / 10)]) ms · max \(ms.last!) ms · \(d.probeMissed) never showed within \(Int(every * 1000)) ms")
                stdout("TYPE-EACH all: \(d.probeMs.map(String.init).joined(separator: " "))")
            }
        } else if has("--double-click") || has("--drag") || has("--type") || has("--key") || has("--hold") || has("--app-switch") || has("--hover") {
            // The pointer, typing and held keys as the phone sends them (Oct 19 2026) — against
            // `mpctl serve` or the real Mac app, to prove each on a real window.
            func point(_ s: String?) -> CGPoint? {
                let v = (s ?? "").split(separator: ",").compactMap { Double($0) }
                return v.count >= 2 ? CGPoint(x: v[0], y: v[1]) : nil
            }
            try? await Task.sleep(nanoseconds: UInt64(seconds / 3 * 1e9))
            d.lastAction = Date()
            if let p = point(flag("--double-click")) {
                stdout("MOUSE double-click at \(p.x), \(p.y): \(client.watchMouse(WatchMouseEvent(.click, at: p, count: 1)))")
                try? await Task.sleep(nanoseconds: 120_000_000)
                client.watchMouse(WatchMouseEvent(.click, at: p, count: 2))
            }
            if let p = point(flag("--hover")) {
                stdout("MOUSE pointer shown, hover to \(p.x), \(p.y)")
                client.watchMouse(WatchMouseEvent(.show, at: p))
                client.watchMouse(WatchMouseEvent(.move, at: p))
            }
            if let v = flag("--drag").map({ $0.split(separator: ",").compactMap { Double($0) } }), v.count == 4 {
                let from = CGPoint(x: v[0], y: v[1]), to = CGPoint(x: v[2], y: v[3])
                stdout("MOUSE drag \(from.x), \(from.y) → \(to.x), \(to.y)")
                client.watchMouse(WatchMouseEvent(.down, at: from))
                for i in 1...20 {
                    let k = Double(i) / 20
                    client.watchMouse(WatchMouseEvent(.drag, at: CGPoint(x: from.x + (to.x - from.x) * k, y: from.y + (to.y - from.y) * k)))
                    try? await Task.sleep(nanoseconds: 16_000_000)
                }
                client.watchMouse(WatchMouseEvent(.up, at: to))
            }
            if let text = flag("--type") {
                stdout("TYPE \(text.count) characters: \(client.watchType(WatchTyping(delete: 0, text: text)))")
            }
            if let name = flag("--key") {
                // --key cmd+shift+f5 : the names of the keyboard's bar.
                let parts = name.split(separator: "+").map(String.init)
                let k = WatchKey(parts.last ?? "", command: parts.contains("cmd"), shift: parts.contains("shift"), control: parts.contains("ctrl"), option: parts.contains("opt"))
                stdout("KEY \(k.glyph): \(client.watchKey(k))")
            }
            if let name = flag("--hold") {
                stdout("HOLD \(name) for a second: \(client.watchKeyState(WatchKey(name), down: true))")
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                client.watchKeyState(WatchKey(name), down: false)
            }
            if has("--app-switch") {
                stdout("APP SWITCH: ⌘ held, Tab, ⌘ let go after a second")
                client.watchKeyState(WatchKey("command"), down: true)
                try? await Task.sleep(nanoseconds: 100_000_000)
                client.watchKey(WatchKey("tab"))
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                client.watchKeyState(WatchKey("command"), down: false)
            }
            try? await Task.sleep(nanoseconds: UInt64(seconds * 2 / 3 * 1e9))
        } else {
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1e9))
        }
        if let listener { client.watchSound(false); _ = listener.finish(seconds: seconds) }
        if screenFit != nil { client.screenFit(FittedScreenRequest(on: false)); try? await Task.sleep(nanoseconds: 2_500_000_000) }
        client.watch(nil)
        try? await Task.sleep(nanoseconds: 300_000_000)
        client.stop()
        stdout("FRAMES \(d.frames) · \(d.bytes / 1024) KB in \(Int(seconds)) s · peak \(d.peakPerSecond) a second")
        return d.frames > 0 ? 0 : 1

    case "roam":
        // The away-and-back proof. With --no-bonjour the phone can only reach the Mac by the
        // addresses it keeps (--dial, or what the Mac told it earlier); --bonjour-after N then lets
        // Bonjour look again, and a remote link should move to the local path by itself.
        let (client, d) = makeClient()
        let t0 = Date()
        client.start()
        do { try await client.connect() } catch { stdout("CONNECT FAILED: \(error)"); return 1 }
        stdout("CONNECTED \(client.isRemote ? "remote (away from home)" : "local (at home)") in \(Int(Date().timeIntervalSince(t0) * 1000)) ms")
        let seconds = Double(flag("--seconds") ?? "8") ?? 8
        let deadline = Date().addingTimeInterval(seconds)
        if let after = flag("--bonjour-after").flatMap(Double.init) {
            try? await Task.sleep(nanoseconds: UInt64(after * 1e9))
            stdout("BONJOUR on")
            client.setBrowsesBonjour(true)
        }
        // The link stays usable through it all: one dictation, whichever path it's on.
        while Date() < deadline, !(flag("--expect") == "home" && d.paths.contains("local")) {
            try? await Task.sleep(nanoseconds: 250_000_000)
        }
        do {
            let ack = try await client.send(Dictation(raw: "roam check", sourceDevice: "mpctl"), delayed: false)
            stdout("ACK \(ack.outcome.rawValue) \(client.isRemote ? "from away" : "at home")")
        } catch { stdout("SEND FAILED: \(error)") }
        stdout("PATHS \(d.paths.isEmpty ? "none" : d.paths.joined(separator: " → ")) · now \(client.isRemote ? "remote" : "local")")
        client.stop()
        switch flag("--expect") {
        case "remote": return d.paths.first == "remote" ? 0 : 1
        case "local": return !client.remoteAddresses.isEmpty || d.paths.isEmpty ? (d.paths.contains("remote") ? 1 : 0) : 0
        case "home": return d.paths.first == "remote" && d.paths.last == "local" ? 0 : 1
        default: return 0
        }

    case "unpair":
        let (client, _) = makeClient()
        client.start()
        guard let mac = client.activeMac else { stdout("not paired"); return 1 }
        await client.unpair(mac.id)
        stdout("unpaired")
        return 0

    case "clean":
        // mpctl clean "<text>" [--level light|medium|heavy|custom] [--instructions "<custom prompt>"]
        guard args.count > 1 else { stdout("usage: mpctl clean <text> [--level …] [--instructions …]"); return 2 }
        let level = flag("--level").flatMap(CleanupLevel.init(rawValue:)) ?? .medium
        CleanupPrompts.setCustomInstructions(flag("--instructions"))
        let r = await Cleaner.clean(args[1], level: level, dictionary: [], language: "en-US")
        stdout(r.cleaned ?? "(kept as spoken\(r.skipped.map { ": " + $0 } ?? ""))")
        return 0

    case "dgram-sim":
        // mpctl dgram-sim [--rtt 80] [--fps 19] [--bytes 30000] [--seconds 60] [--seeds 3]: the TCP lane
        // vs video datagrams in simulated time over the relay's link model (VideoDatagramBench).
        let rtt = (Double(flag("--rtt") ?? "80") ?? 80) / 1000
        let fps = Double(flag("--fps") ?? "19") ?? 19
        let n = Int(fps * (Double(flag("--seconds") ?? "60") ?? 60))
        let bytes = Int(flag("--bytes") ?? "30000") ?? 30_000
        let seeds = Int(flag("--seeds") ?? "3") ?? 3
        for loss in [0, 0.01, 0.02, 0.05] {
            for dg in [false, true] {
                var rs: [VideoDatagramBench.Result] = []
                for seed in 1...seeds { rs.append(VideoDatagramBench.run(datagrams: dg, loss: loss, rtt: rtt, fps: fps, frames: n, bytes: bytes, seed: UInt64(seed))) }
                func avg(_ k: (VideoDatagramBench.Result) -> Double) -> String { String(format: "%.0f", rs.map(k).reduce(0, +) / Double(rs.count)) }
                func sum(_ k: (VideoDatagramBench.Result) -> Int) -> Int { rs.map(k).reduce(0, +) }
                let shown = sum { $0.shown }, all = sum { $0.frames }
                let ov = rs.map { $0.overhead }.reduce(0, +) / Double(rs.count) * 100
                var line = "SIM loss \(Int(loss * 100))% \(dg ? "datagrams" : "lane     ") · shown \(String(format: "%.1f", Double(shown) / Double(all) * fps)) fps (\(shown)/\(all)) · "
                line += "given up \(sum { $0.givenUp }) · keyframes \(sum { $0.keyframesAsked }) · p50 \(avg { $0.p50 }) · p95 \(avg { $0.p95 }) · p99 \(avg { $0.p99 }) · max \(avg { $0.max }) ms · "
                line += "overhead \(String(format: "%.1f", ov))%"
                if dg { line += " · rebuilt \(sum { $0.recovered }) · NACKs \(sum { $0.nacks }) · resent \(sum { $0.resent })" }
                stdout(line)
            }
        }
        return 0

    case "relay":
        return await LossyRelay.run()

    case "probe":
        return await Probe.run()

    case "cleanup-eval":
        return await CleanupEval.run(file: flag("--file"), level: flag("--level"), only: flag("--only"))

    case "alpha-bench":
        return await AlphaBench.run()

    case "encode-bench":
        return await EncodeBench.run()

    case "wake-testset":
        return await WakeBench.generate(dir: args.count > 1 ? args[1] : "wake-testset")
    case "wake-bench":
        if #available(macOS 26.0, *) { return await WakeBench.bench(dir: args.count > 1 ? args[1] : "wake-testset") }
        stdout("needs macOS 26")
        return 2
    case "wake-soak":
        if #available(macOS 26.0, *) { return await WakeBench.soak() }
        stdout("needs macOS 26")
        return 2

    default:
        stdout("unknown command \(command)")
        return 2
    }
}

let code = await run()
exit(code)
