import AVFoundation
import Combine
import Foundation
import MacrophoneKit
import SwiftUI
import WidgetKit
import UIKit

/// What the status line under the mic says. Four states matter most (listening, sending,
/// delivered, queued); the rest are the honest edges around them.
enum DeliveryStatus: Equatable {
    case ready
    case listening
    case cleaning
    case sending(mac: String, to: RouteNote?)
    case delivered(mac: String, detail: String?, late: Bool, to: RouteNote?)
    case duplicate
    case queued
    case copiedOnPhone
    case failed(mac: String, detail: String?)
    /// The Mac has the words; waiting to hear where they landed (its countdown, then the paste).
    case landing(mac: String, to: RouteNote?)
    /// Where they landed: in the app (a mint ✓), or not — and why (rose; ochre when copied instead).
    case landed(Landing)
    /// The Mac took the words but never said where they landed.
    case unconfirmed(mac: String)
    case nothingHeard
    case notice(String)
    case problem(String, openSettings: Bool)
}

/// Which target a dictation went to, for the status line: "Sent to Messages — you said “Messages” first".
struct RouteNote: Equatable {
    var name: String
    /// The lead-in as heard, when saying it picked the target.
    var spoken: String?
    /// Paste & send was on for it.
    var send = false
}

/// How one dictation is routed: where, paste or send, and the words to clean and send.
struct Route: Equatable {
    var target: TargetRef
    var send: Bool
    /// The transcript with any spoken name taken off.
    var body: String
    /// The name as heard ("Messages", "Claude"), when saying it picked the target.
    var spoken: String?
    /// An open app's name said first ("Messages, …") picked it.
    var spokenTarget = false
}

enum AppSheet: String, Identifiable {
    case history, settings, pairing, customCleanup, openApp, macControls, macs
    /// Once, after the first Mac is paired: use it away from home? (Nov 7 2026)
    case awayOffer
    var id: String { rawValue }
}

/// How a paired Mac stands, for the Macs list and the pill's menu.
enum MacStanding: Equatable {
    case connected(LinkRoute?)
    case looking
    case notFound
    /// Not the active Mac: on this network (Bonjour sees it) or not.
    case nearby(Bool)

    var words: String {
        switch self {
        case .connected(let r): return r.map { "Connected · \($0.short)" } ?? "Connected"
        case .looking: return "Looking for it"
        case .notFound: return "Not found right now"
        case .nearby(true): return "On this network"
        case .nearby(false): return "Not nearby"
        }
    }
}

enum PairingPhase: Equatable {
    case idle
    case connecting(String)
    /// Code pairing: the six digits to compare, and the Mac's name.
    case showingCode(String, String)
    case paired(String)
    case failed(String)
}

@MainActor
final class AppModel: ObservableObject {
    static let shared = AppModel()

    let settings = Settings()
    let recorder = Recorder()
    /// The picked app's window, live (Watching).
    let watcher = Watcher()
    /// The Mac's sound with the window (off unless the person turned it on).
    let macAudio = MacAudioPlayer()
    /// The active Mac's desktop picture, behind the screens (Nov 1 2026, Model/WallpaperStore.swift).
    let wallpaper = WallpaperStore()
    let queue = DeliveryQueue(url: AppFiles.queue)
    /// Words never die with the app (Nov 9 2026): a dictation is written here the moment the mic
    /// closes and taken out once the Mac has it or the queue does. Cleanup can take most of a
    /// minute on a long prompt and the phone is often pocketed at once — iOS suspends the app
    /// ~25 s in and may then kill it, and until now the words were only in memory until cleanup
    /// finished (and a send cut short stayed "Sending" in History for ever). What's still here at
    /// the next launch goes into the queue as it was said, uncleaned.
    private let inFlightWords = DeliveryQueue(url: AppFiles.inFlight)
    let log = DiagnosticLog(url: AppFiles.log)
    private let history: HistoryStore<HistoryItem>
    private let pairingStore = KeychainPairingStore(service: "com.sameer.macrophone.pairing", directory: AppFiles.directory)
    private(set) var client: LinkClient

    // Published state the screens read.
    @Published var status: DeliveryStatus = .ready {
        didSet {
            if status != oldValue, note != nil { note = nil }
            if status != oldValue { pillSaidIt = false }
        }
    }
    /// The landed pill said where these words went (`showLanding`): the status line doesn't say
    /// it again once the pill has gone — it read as an echo (Nov 4 2026).
    private(set) var pillSaidIt = false
    /// A control just changed: the status line says what it now does, for a few seconds.
    @Published private(set) var note: String?
    private var noteTask: Task<Void, Never>?
    @Published private(set) var latest: HistoryItem?
    @Published private(set) var historyItems: [HistoryItem] = []
    @Published private(set) var linkState: LinkClient.State = .notPaired
    /// Connected over an address the Mac gave for away (or one typed here), not Bonjour: the
    /// status line says "away from home" (Oct 17 2026).
    @Published private(set) var isRemote = false
    /// How it's connected to the Mac: home network, nearby (direct Wi-Fi), Tailscale, internet.
    @Published private(set) var linkRoute: LinkRoute?
    /// Where the paired Mac can be reached from away, in the order they'd be dialled — what it
    /// told this iPhone at home (with Remote access on), plus the one address typed in Settings.
    @Published private(set) var remoteAddresses: [RemoteAddress] = []
    @Published private(set) var discoveredMacs: [DiscoveredMac] = []
    /// iOS is blocking the local network for this app — nothing can be found until it's on.
    @Published private(set) var localNetworkDenied = false
    /// The Mac's open apps/windows with somewhere to type, newest first (cached while it's away).
    @Published private(set) var liveTargets: [LiveTarget] = []
    /// A photo or file on its way (its words for the status line).
    @Published private(set) var sendingAttachment: String?
    /// The next photo or file picked goes to the Mac's Downloads (the menu's Save to Mac's Downloads).
    var attachToDownloads = false

    /// Every window on the Mac's screen (AllWindows): the window switcher lists them all.
    @Published private(set) var everyWindow: [LiveTarget] = []

    /// The chats you're in that answered you: their apps wear a mark in Send to.
    @Published private(set) var needsYou: [NeedsYou] = []
    /// The Mac's windows on watch for changes (Model/WindowAlerts.swift).
    @Published var alertWatches: [AlertWatch] = []
    /// The Mac sent its list since the link last connected (so "Not open on your Mac" is current).
    @Published private(set) var targetsCurrent = false
    /// The active Mac: the one the mic sends to, the window view shows and the pill names.
    @Published private(set) var pairedMac: PairedPeer?
    /// Every Mac this iPhone is paired with, in the order they were paired (Oct 19 2026).
    @Published private(set) var pairedMacs: [PairedPeer] = []
    @Published var pairing: PairingPhase = .idle
    @Published var sheet: AppSheet?
    /// Where Settings opens when something asked for a page in it (the away guide); cleared when it closes.
    @Published var settingsOpenPath: [SettingsRoute]?
    @Published private(set) var cleanupAvailability: CleanupAvailability = .osTooOld
    @Published var showOnboarding: Bool
    @Published private(set) var recorderPhase: Recorder.Phase = .idle
    /// Bumped when the person should notice the Filament (delivered/queued/error).
    @Published private(set) var pulse = 0

    /// The local network prompt is explained in onboarding before the first browse.
    @AppStorage("link.networkExplained") var networkExplained = false
    @AppStorage("onboarding.done") var onboardingDone = false

    private var bag = Set<AnyCancellable>()
    private var flushing = false
    private(set) var sceneActive = false
    /// The Duo (Oct 25 2026): the window view was opened by the pose (the inner screen), not by
    /// him — closing the phone closes it again, so the cover screen is where he left it.
    var openedByPose = false
    var lastPose: FoldPose = .closed
    /// A Shortcut / control / Siri picked the target for this one recording.
    private var recordingOverride: SendSelection?
    private var textWaiters: [CheckedContinuation<String?, Never>] = []
    private var backgroundTask: UIBackgroundTaskIdentifier = .invalid
    private var statusReset: Task<Void, Never>?
    /// The dictation whose landing the status line is waiting on, and the wait itself.
    private var awaitingLanding: (id: UUID, mac: String, late: Bool, ackDetail: String?)?
    private var landingWait: Task<Void, Never>?
    /// How long after the Mac's ack to wait for where it landed (its 2.5 s countdown included).
    static let landingTimeout: TimeInterval = 12

    private init() {
        let t0 = LaunchClock.millisecondsSinceProcessStart
        history = HistoryStore(url: AppFiles.history, capacity: 50, enabled: UserDefaults.standard.object(forKey: Settings.K.history) as? Bool ?? true)
        client = Self.makeClient(store: pairingStore, name: settings.deviceName, log: log)
        showOnboarding = !UserDefaults.standard.bool(forKey: "onboarding.done")
        client.delegate = self
        linkState = client.state
        refreshMacs()
        // The active Mac's own Send to pick (a phone from before several Macs: its one set).
        settings.useMac(pairedMac?.id)
        // The desktop picture is the active Mac's (its kept one at launch and on a switch).
        $pairedMac.map { $0?.id }.removeDuplicates().sink { [weak self] id in self?.wallpaper.useMac(id) }.store(in: &bag)
        remoteAddresses = client.remoteAddresses
        recorder.log = log
        watcher.log = log
        watcher.sendWatch = { [weak self] t in self?.client.watch(t) ?? false }
        watcher.sendAction = { [weak self] a in self?.client.watchAction(a) }
        watcher.sendClick = { [weak self] p in self?.client.watchClick(p) }
        watcher.sendRightClick = { [weak self] p in self?.client.watchRightClick(p) ?? false }
        watcher.sendWindow = { [weak self] c in self?.client.watchWindow(c) ?? false }
        watcher.sendKey = { [weak self] k in self?.client.watchKey(k) ?? false }
        watcher.sendShape = { [weak self] s in self?.client.watchShape(s) ?? false }
        watcher.sendScreenFit = { [weak self] r in self?.client.screenFit(r) ?? false }
        watcher.sendScroll = { [weak self] p, d in self?.client.watchScroll(at: p, by: d) }
        watcher.sendScrollPhase = { [weak self] phase, p in self?.client.watchScrollPhase(phase, at: p) }
        watcher.sendChoose = { [weak self] p, i in self?.client.watchChoose(p, index: i) }
        watcher.sendKeyframe = { [weak self] in self?.client.watchKeyframe() ?? false }
        watcher.sendSeen = { [weak self] seq in self?.client.watchSeen(seq) }
        watcher.sendFit = { [weak self] f in self?.client.watchFit(f) ?? false }
        watcher.macFeatures = { [weak self] in self?.client.macFeatures ?? [] }
        watcher.macID = { [weak self] in self?.pairedMac?.id }
        watcher.onLeaving = { WindowSwitch.shared.leaving() }
        macAudio.log = log
        macAudio.attach(client)
        macAudio.bind(watcher: watcher, recorderPhase: recorder.$phase.eraseToAnyPublisher(), remote: $isRemote.eraseToAnyPublisher(),
                      link: $linkState.eraseToAnyPublisher())
        MacPermissionsState.shared.showOnMac = { [weak self] in self?.client.showPermissionsOnMac() ?? false }
        MacPermissionsState.shared.canShowOnMac = { [weak self] in self?.client.canShowMacPermissions ?? false }
        // The keyboard, the trackpad and held keys (Oct 19 2026), each only to a Mac that named it.
        watcher.input.sendMouse = { [weak self] e in self?.client.watchMouse(e) ?? false }
        watcher.input.sendType = { [weak self] t in self?.client.watchType(t) ?? false }
        watcher.input.sendKeyState = { [weak self] k, down in self?.client.watchKeyState(k, down: down) ?? false }
        watcher.input.sendKey = { [weak self] k in self?.client.watchKey(k) ?? false }
        watcher.onClosed = { [weak self] name, target in self?.windowClosed(name, target) }
        watcher.onNotOpen = { [weak self] name, target in self?.watchedAppNotOpen(name, target) }
        watcher.appOpening = { [weak self] t in t.bundleID.map { self?.isOpening($0) ?? false } ?? false }
        // A window held while the link is made (Nov 7 2026): nothing over it while the app comes
        // up or comes back; then "Connecting to ‹Mac›…", or "Reconnecting…" after a real drop.
        watcher.macName = { [weak self] in self?.macName ?? "your Mac" }
        Publishers.CombineLatest3($settling, $returning, $reconnecting)
            .sink { [weak self] settling, returning, reconnecting in
                self?.watcher.linkLooks(quiet: settling || returning, reconnecting: reconnecting)
            }
            .store(in: &bag)
        AgentAlerts.shared.install(self)
        // The app icon's long press follows the pick, the open apps and the windows watched.
        QuickActions.install(self)
        // The Duo's pose (Oct 25 2026): the inner screen opens the pick's window by itself, the
        // deck follows the pose, and closing the phone puts things back.
        Posture.shared.log = log
        Posture.shared.$pose.removeDuplicates().sink { [weak self] p in self?.poseChanged(p) }.store(in: &bag)
        // Looking at a chat that answered settles its mark.
        watcher.$target.compactMap { $0 }.sink { [weak self] t in self?.clearNeeds(for: t) }.store(in: &bag)
        Task { await AgentAlerts.shared.subscribeInCloud() }
        // Notifications are asked for the first time a window is watched — the moment they make sense.
        watcher.$isOpen.filter { $0 }.first().sink { [weak self] _ in
            guard self?.settings.agentAlerts == true || self?.settings.chatAnswers == true else { return }
            Task { await AgentAlerts.shared.askIfNeeded() }
        }.store(in: &bag)
        recorder.onFinish = { [weak self] outcome in self?.recordingFinished(outcome) }
        recorder.$phase.sink { [weak self] in self?.recorderPhase = $0 }.store(in: &bag)
        // Cleanup while you talk: every pause (all the words settled), what's been said is cleaned
        // in the background; stopping after a pause finds it done.
        recorder.words.$parts
            .filter { !$0.settled.isEmpty && $0.pending.isEmpty }
            .map(\.settled)
            .removeDuplicates()
            .debounce(for: .milliseconds(350), scheduler: RunLoop.main)
            .sink { [weak self] settled in self?.cleanAhead(settled) }
            .store(in: &bag)
        // Type as I speak: each change of the settled words is a piece for the Mac (LiveTyping).
        recorder.words.$parts
            .map(\.settled)
            .removeDuplicates()
            .sink { [weak self] settled in self?.typeLive(settled) }
            .store(in: &bag)
        recorder.$softCapReached.filter { $0 }.sink { [weak self] _ in
            Haptics.caution()
            self?.objectWillChange.send()
        }.store(in: &bag)
        if let mac = pairedMac { liveTargets = Self.loadTargets(for: mac.id) }
        refreshHistory()
        refreshAvailability()
        recoverInFlightWords()
        // One line (each write rewrites the log file) and no keychain read: launch stays light.
        log.add("app launched, version \(Bundle.main.shortVersion) (\(Bundle.main.buildNumber)), \(queue.count) queued; "
                + "language \(settings.language); cleanup \(cleanupAvailability.isAvailable ? "available" : "unavailable"); open apps cached: \(liveTargets.count); "
                + "model ready \(LaunchClock.millisecondsSinceProcessStart) ms after launch (its own setup \(LaunchClock.millisecondsSinceProcessStart - t0) ms)")
    }

    private static func makeClient(store: KeychainPairingStore, name: String, log: DiagnosticLog) -> LinkClient {
        let c = LinkClient(identity: DeviceIdentity.load(name: name), store: store,
                           appVersion: Bundle.main.shortVersion, osDescription: "iOS \(UIDevice.current.systemVersion)")
        c.log = log
        // The phone's choice (for that Mac) goes to it after every welcome, so on reconnect the phone's wins.
        c.selectionProvider = { [weak c] in Settings.storedSelection(mac: c?.activeMac?.id) }
        // A Mac that reads questions off windows tells this phone when one asks (AgentAlerts);
        // one with remote access on tells it where it can be reached from away; one that can sends
        // the watched window as video (Watcher decodes it).
        c.features = [Attention.feature, RemoteAccess.feature, WatchVideo.feature, NeedsYou.feature,
                      ClipboardItem.feature, AttachmentChunk.feature, AllWindows.feature, EveryApp.feature, SaveToDownloads.feature, MacSound.feature] + (AgentAlerts.cloudReady ? [Attention.cloudFeature] : [])
        // The Mac says what it's allowed to do (MacPermissionNote.swift).
        c.features.append(MacPermissions.feature)
        // The Mac's displays, Wake Your Mac, Mac Controls (Oct 19 2026, Model/MacReach.swift).
        c.features += [Displays.feature, WakeInfo.feature, MacControl.feature, MacVolume.feature, FittedScreen.feature]
        // Keep Awake: the Mac on with its lid closed, from Control Center (Nov 7 2026, Model/KeepAwakeModel.swift).
        c.features.append(KeepAwakeStatus.feature)
        // The Mac's desktop picture, behind the screens (Nov 1 2026, Model/WallpaperStore.swift).
        c.features.append(MacWallpaper.feature)
        // The watched window's real corners, read on the Mac (Nov 9 2026, UI/WatchPanel.swift).
        c.features.append(WatchWindowMask.feature)
        // Windows on watch, and every alert with a picture of its window (Nov 6 2026).
        c.features.append(MacAlerts.feature)
        // "When a chat answers you", and how it stands (Nov 8 2026): the Mac follows the chats this
        // phone writes to and tells it their answers while it's on.
        c.features.append(ChatAnswers.feature)
        c.features.append(ChatAnswers.offWord)   // chats alert only when on watch (Nov 29 2026)
        // With the notification extension in the app, a picture that comes through iCloud shows too.
        if Bundle.main.builtInPlugInsURL.map({ FileManager.default.fileExists(atPath: $0.appendingPathComponent("MacrophoneAlerts.appex").path) }) == true {
            c.features.append(MacAlerts.cloudPictureFeature)
        }
        // Undo the last paste, from the landed pill (Nov 3 2026, Core/UndoPaste.swift).
        c.features.append(UndoPaste.feature)
        // The Mac's pointer shape, drawn as the trackpad's pointer (Nov 1 2026, UI/TrackpadView.swift).
        c.features.append(MacCursor.feature)
        // What's in front on the Mac, one tap away (Nov 7 2026, Model/FrontWindowHere.swift).
        c.features.append(FrontWindow.feature)
        #if DEBUG
        // MACROPHONE_VIDEO=0: a phone from before video (pictures), to compare the two.
        if DebugHooks.env["MACROPHONE_VIDEO"] == "0" { c.features.removeAll { $0 == WatchVideo.feature } }
        #endif
        return c
    }

    /// A Mac's open apps as last heard. The one file from before several Macs becomes the first
    /// Mac's, once.
    private static func loadTargets(for mac: UUID) -> [LiveTarget] {
        let url = AppFiles.targets(for: mac)
        if !FileManager.default.fileExists(atPath: url.path), FileManager.default.fileExists(atPath: AppFiles.legacyTargets.path) {
            try? FileManager.default.moveItem(at: AppFiles.legacyTargets, to: url)
        }
        guard let d = try? Data(contentsOf: url) else { return [] }
        return (try? JSONDecoder().decode([LiveTarget].self, from: d)) ?? []
    }

    private func saveTargets(_ list: [LiveTarget]) {
        if let mac = pairedMac, let d = try? JSONEncoder().encode(list) { try? d.write(to: AppFiles.targets(for: mac.id), options: .atomic) }
        // The control's and the widget's lists follow the active Mac.
        CachedTarget.save(list.map { CachedTarget(id: "app:\($0.bundleID)#\($0.windowKey ?? "")", name: $0.title) })
        publishWidget()
    }

    /// The Watch widget's four apps: the newest window of each of the four apps used most
    /// recently, with its icon and the ember mark when a chat there answered you. The widget
    /// reloads only when that changes.
    func publishWidget() {
        var seen = Set<String>()
        let apps = liveTargets.filter { seen.insert($0.bundleID).inserted }.prefix(WidgetApp.limit).map { t in
            WidgetApp(id: "app:\(t.bundleID)#\(t.windowKey ?? "")", name: t.appName, icon: t.icon,
                      needsYou: needsYou.contains { $0.bundleID == t.bundleID })
        }
        if WidgetApp.save(Array(apps)) { WidgetCenter.shared.reloadTimelines(ofKind: WidgetApp.kind) }
    }

    // MARK: Several Macs

    private func refreshMacs() {
        #if DEBUG
        if debugPairingLocked { return }   // the fake Macs stay (a real Mac's addresses would refresh them)
        #endif
        pairedMacs = client.pairedMacs
        pairedMac = client.activeMac
    }

    /// Another paired Mac becomes the active one: the link moves to it, and everything the
    /// screens show of a Mac — its open apps, its Send to pick, its marks, its displays — is
    /// that Mac's. A dictation still on its way to the Mac before stays queued for it.
    func switchMac(to id: UUID, direction: Int? = nil, haptic: Bool = true) {
        guard id != pairedMac?.id, let mac = pairedMacs.first(where: { $0.id == id }) else { return }
        macRollUp = Self.rollsUp(from: pairedMac?.id, to: id, direction: direction, in: pairedMacs)
        log.add("switching to another Mac")
        if watcher.isOpen { watcher.close() }
        client.setActiveMac(id)
        adoptMac(mac)
        if haptic { Haptics.pick() }
    }

    /// The next (1, a swipe up) or previous (−1, a swipe down) Mac, round the list.
    @discardableResult
    func stepMac(_ step: Int) -> PairedPeer? {
        guard let next = MacRoster.step(step, from: pairedMac?.id, in: pairedMacs) else { return nil }
        switchMac(to: next.id, direction: step)
        return next
    }

    /// Which way the pill's name rolls on the switch under way: up for the next Mac (a swipe
    /// up), down for the one before. Picked from the list when it wasn't a swipe.
    @Published private(set) var macRollUp = true

    static func rollsUp(from old: UUID?, to new: UUID, direction: Int?, in macs: [PairedPeer]) -> Bool {
        if let direction { return direction > 0 }
        guard let i = macs.firstIndex(where: { $0.id == old }), let j = macs.firstIndex(where: { $0.id == new }) else { return true }
        return j > i
    }

    /// The screens take on a Mac (the one just made active, just paired, or the one left after
    /// another was forgotten); nil when none is paired.
    private func adoptMac(_ mac: PairedPeer?) {
        recordingOverride = nil
        PointerShape.shared.set(nil)
        settings.useMac(mac?.id)
        liveTargets = mac.map { Self.loadTargets(for: $0.id) } ?? []
        targetsCurrent = false
        needsYou = []
        alertWatches = []
        everyWindow = []
        macApps = []
        macAppsLoaded = false
        reach.set([])
        refreshMacs()
        remoteAddresses = client.remoteAddresses
        isRemote = client.isRemote
        linkRoute = client.route
        linkState = client.state
        // The control's and the widget's lists follow the active Mac.
        CachedTarget.save(liveTargets.map { CachedTarget(id: "app:\($0.bundleID)#\($0.windowKey ?? "")", name: $0.title) })
        publishWidget()
        MacrophoneShortcuts.updateAppShortcutParameters()
        if queue.isEmpty || mac == nil { if case .queued = status { status = .ready } }
        else if let mac, queue.hasEntries(for: mac.id) { status = .queued }
    }

    /// How a paired Mac stands right now, for the lists: the active one by the link; another by
    /// whether Bonjour sees it on this network.
    func standing(of mac: PairedPeer) -> MacStanding {
        if mac.id == pairedMac?.id {
            switch linkState {
            case .connected: return .connected(linkRoute)
            case .unreachable: return .notFound
            case .notPaired: return .nearby(false)
            default: return .looking
            }
        }
        return .nearby(client.isNearby(mac.id))
    }

    // MARK: Derived

    var isPaired: Bool { pairedMac != nil }
    var isConnected: Bool { if case .connected = linkState { return true }; return false }
    /// Paired, and the Mac wasn't found (not merely still being looked for).
    var isUnreachable: Bool { if case .unreachable = linkState { return true }; return false }
    var macName: String { pairedMac?.name ?? "your Mac" }

    /// Where the next dictation goes (a Shortcut's pick wins while it records).
    var selection: SendSelection { recordingOverride ?? settings.selection }

    /// The open app a target names, if it's open on the Mac right now.
    func liveTarget(for ref: TargetRef) -> LiveTarget? { liveTargets.first { ref.matches($0) } }

    /// A remembered app that isn't open on the Mac (it'll copy instead).
    func isNotOpen(_ ref: TargetRef) -> Bool {
        // The Whole Screen is never "not open" (Nov 8 2026, round 3: the status line said
        // "Whole Screen isn't open on your Mac — it'll be copied instead").
        guard case let .app(bid, _, _) = ref, !DesktopWatch.isDesktop(ref), targetsCurrent || !liveTargets.isEmpty else { return false }
        // Just opened from here: its window may take a moment to show up.
        if isOpening(bid) { return false }
        return liveTarget(for: ref) == nil
    }

    /// The level cleanup will run at, after availability (and the language: English only).
    var effectiveCleanupLevel: CleanupLevel {
        guard cleanupAvailability.isAvailable, settings.isEnglish else { return .off }
        return settings.cleanupLevel
    }

    /// Paste or Paste & send for a target: the current choice's own setting, else what was last
    /// used with it.
    func sendSetting(for ref: TargetRef) -> Bool {
        guard ref.canSend else { return false }
        if ref == settings.selection.target { return settings.selection.send }
        return settings.rememberedSend(for: ref)
    }

    /// Picks the target for one transcript: an open app's name said first ("Messages, …") >
    /// a Shortcut's pick > the Send-to choice.
    func route(for raw: String) -> Route {
        if isPaired, !liveTargets.isEmpty, let m = SpokenTarget.match(raw, targets: liveTargets) {
            let ref = m.target.ref
            return Route(target: ref, send: sendSetting(for: ref), body: m.text, spoken: m.target.appName, spokenTarget: true)
        }
        let sel = selection
        return Route(target: sel.target, send: sendSetting(for: sel.target), body: raw)
    }

    /// Where this one goes while the words come in: a spoken name shows up the moment it's heard.
    func liveRoute(_ transcript: String) -> (target: TargetRef, send: Bool, byVoice: Bool) {
        let r = route(for: transcript)
        return (r.target, r.send, r.spoken != nil)
    }

    func routeNote(_ id: UUID) -> RouteNote? {
        guard let item = historyItems.first(where: { $0.id == id }) ?? (latest?.id == id ? latest : nil),
              let name = item.targetName else { return nil }
        return RouteNote(name: name, spoken: item.spokenPrefix, send: item.dictation.send == true)
    }

    func refreshAvailability() {
        cleanupAvailability = Cleaner.availability(language: settings.language)
        // The mic and the newer speech engine, made ready ahead of the tap (the model fetched when
        // it isn't on the phone yet).
        recorder.ready(language: settings.language, contextualStrings: settings.dictionary)
        Haptics.readyMic()
        // A permission turned off in Settings says so before the first tap, not after it (Nov 5
        // 2026): the mic shows its off look and the desktop the way to turn it on. (iOS relaunches
        // the app when it's turned back on.)
        if case .ready = status, let off = Recorder.permissionOff {
            startError = off
            status = .problem(off.message, openSettings: true)
        }
        #if DEBUG
        if DebugHooks.env["MACROPHONE_CLEANUP_AVAILABLE"] == "1" { cleanupAvailability = .available }
        #endif
    }

    // MARK: Lifecycle

    /// The first moments after the app comes up, while the link is still being made: not being
    /// connected yet isn't news (Nov 3 2026, Sameer: elements "briefly stutter or glitch before
    /// correcting … specifically when I open the app" — the cover's Mac pill popped in for the
    /// second it took to connect, then out again).
    @Published private(set) var settling = true
    private var settleTask: Task<Void, Never>?

    private func beginSettling() {
        settling = true
        settleTask?.cancel()
        settleTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            guard !Task.isCancelled else { return }
            self?.settling = false
        }
    }

    /// The link to the Mac dropped and is being made again (Nov 5 2026): the status line says
    /// "Reconnecting to ‹Mac›…" whatever the link goes through meanwhile (looking, connecting, not
    /// found), for `WatchReconnect.limit` — then what's true now, as ever. A window being watched
    /// holds its last picture for as long (`Watcher.Phase.reconnecting`).
    @Published private(set) var reconnecting = false
    private var reconnectTask: Task<Void, Never>?
    /// The Mac the link was last made to (a switch to another Mac is no reconnect).
    private var connectedMacID: UUID?
    /// Connected when the app left the screen: coming back is a reconnect (the link is let go in
    /// the background).
    private var connectedWhenLeft = false

    private func beginReconnecting() {
        reconnecting = true
        reconnectTask?.cancel()
        reconnectTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(WatchReconnect.limit * 1_000_000_000))
            guard !Task.isCancelled else { return }
            self?.reconnecting = false
            self?.waitingWatch = nil
        }
    }

    private func endReconnecting() {
        reconnectTask?.cancel()
        if reconnecting { reconnecting = false }
    }

    // MARK: Back without a hitch (Nov 7 2026)

    // The link is let go in the background and made again on return — ~400 ms on home Wi-Fi —
    // and every return flashed "Reconnecting to ‹Mac›…", a dimmed Whole Screen and Mac Controls,
    // and the eye badge gone from the pick. Now the looks hold from the moment the app leaves
    // (the app switcher's snapshot and the first frame back show the populated bar) until the
    // link is back or `returnGrace` after it's active again; only then is a link still down a
    // reconnect, as before.

    /// From leaving the screen with the link up until it's back, or the grace after returning
    /// runs out. Nothing on screen says "not connected" meanwhile.
    @Published private(set) var returning = false
    private var returnTask: Task<Void, Never>?
    static let returnGrace: TimeInterval = 1.5
    /// The link last session ended connected (`link.wasConnected`): at launch, `settling`, the
    /// looks start connected too.
    private var connectedLastSession = UserDefaults.standard.bool(forKey: "link.wasConnected")
    /// How the Mac was reached when the link was last up: the pill's glyph while the looks hold.
    @Published private(set) var lastRoute: LinkRoute?
    /// Watch asked for while the link was on its way back: runs on the connect (never dropped).
    private var waitingWatch: TargetRef?
    /// What's in front on the Mac, as it last said (Model/FrontWindowHere.swift).
    @Published var macFront: MacFront?
    /// Watch What's in Front was asked for (a quick action, the control, the intent) and waits for the Mac.
    var waitingFront = false
    var frontTimeout: Task<Void, Never>?

    /// Connected, or as good as, for looks only: the eye badge, the needs marks, the menu bar's
    /// extras, the cover bar's items, the pill's light. An action needing the link waits for
    /// `isConnected` (`watchWhenConnected`).
    var looksConnected: Bool { isConnected || (isPaired && (returning || (settling && connectedLastSession))) }

    /// The route the pill shows: the live one, else the last while the looks hold.
    var shownRoute: LinkRoute? { isConnected ? linkRoute : looksConnected ? lastRoute : nil }

    private func holdLooks() {
        returnTask?.cancel()
        returning = true
    }

    /// Back on screen: the link gets `returnGrace` to come back quietly; still down after that,
    /// it's a reconnect (the status line says so, as a drop while here does).
    private func beginReturnGrace() {
        guard returning else { return }
        returnTask?.cancel()
        returnTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(Self.returnGrace * 1_000_000_000))
            guard let self, !Task.isCancelled, self.returning else { return }
            self.returning = false
            if !self.isConnected, self.isPaired { self.beginReconnecting() } else { self.waitingWatch = nil }
        }
    }

    private func endReturning() {
        returnTask?.cancel()
        if returning { returning = false }
    }

    /// Watch, asked for while the link only looks up: it opens the moment the Mac is back.
    func watchWhenConnected(_ target: TargetRef) {
        if isConnected { watcher.open(target); return }
        guard looksConnected || reconnecting else { return }
        waitingWatch = target
        log.add("watch asked for while the link comes back — waiting for it")
    }

    func scenePhaseChanged(_ phase: ScenePhase) {
        switch phase {
        case .active:
            if !sceneActive, connectedWhenLeft { beginReturnGrace() }
            connectedWhenLeft = false
            if !sceneActive { beginSettling() }
            sceneActive = true
            recorder.micAhead = true
            recorder.soundWanted = { [weak self] in self?.macAudio.wantsSession ?? false }
            endBackgroundTask()
            refreshAvailability()
            if networkExplained || isPaired { client.start() }
            // A window that was being watched comes back by itself (the link reconnects first);
            // its held picture stays bare through the grace.
            watcher.sceneBecameActive(quietFor: returning ? Self.returnGrace : 0)
            if pendingStart { pendingStart = false; Task { await startRecording(override: recordingOverride) } }
        case .background:
            if sceneActive {
                connectedWhenLeft = isConnected
                // The looks hold from here: the link's states while away change nothing on screen.
                if connectedWhenLeft { holdLooks() }
            }
            sceneActive = false
            recorder.rest()
            watcher.pause(.leftScreen)
            enterBackground()
        default:
            break
        }
    }

    private var pendingStart = false
    /// The whole screen was asked for (a quick action, Watch) before the Mac was connected: it
    /// opens on the connect (only then does the Mac say it can show it).
    var waitingWholeScreen = false
    /// Dictations between "stopped" and "the Mac answered" (or queued).
    private var inFlight = 0

    private func enterBackground() {
        beginBackgroundTask()
        // Words held for a word's card don't wait on a card nobody is looking at.
        if heldOutcome != nil { cancelFix() }
        if recorder.isActive {
            #if DEBUG
            if debugSimulating { recorder.endSimulation(); debugSimulating = false }
            #endif
            recorder.stop(.interrupted("The app was closed"))
        }
        Task {
            // Finish what's in flight (recognition, cleanup, a send, the queue), then let go.
            let deadline = Date().addingTimeInterval(25)
            while Date() < deadline, !sceneActive, recorder.isActive || processing || inFlight > 0 || (!queue.isEmpty && isConnected) || flushing {
                try? await Task.sleep(nanoseconds: 250_000_000)
            }
            if !sceneActive {
                client.stop()
                log.add("link paused in background, \(queue.count) queued")
            }
            endBackgroundTask()
        }
    }

    private func beginBackgroundTask() {
        guard backgroundTask == .invalid else { return }
        backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "Finish dictation") { [weak self] in
            MainActor.assumeIsolated { self?.endBackgroundTask() }
        }
    }

    private func endBackgroundTask() {
        guard backgroundTask != .invalid else { return }
        UIApplication.shared.endBackgroundTask(backgroundTask)
        backgroundTask = .invalid
    }

    /// Called once the person has seen what the local network prompt is for.
    func startLink() {
        networkExplained = true
        client.start()
    }

    // MARK: Recording

    @Published private(set) var startError: Recorder.StartError?
    /// True from the moment recording stops until the dictation is in history (cleanup runs here).
    @Published private(set) var processing = false
    /// The cleaned words are being shown before they go: the words' view stays up for them.
    private var polishHold: UUID?

    func toggleRecording() {
        if recorder.isActive { stopRecording() } else { Task { await startRecording() } }
    }

    func startRecording(override asked: SendSelection? = nil) async {
        guard !recorder.isActive else { return }
        recordingStartedHidesChip()
        // Words still waiting on a word's card (the mic closed while it was up) go now, with the
        // fixes made so far: a new recording must never leave them behind.
        if heldOutcome != nil { fixDraft = nil; releaseHeldWords() }
        wordFixes = []
        fixDraft = nil
        // Full screen on the Duo (Nov 3 2026, Sameer: "it should default to pasting wherever the
        // cursor is … so it can actually be used as text input anywhere"): the words go to Where
        // I'm typing — whatever field he last tapped into on the Mac — not the Send to pick.
        // Pasted only, never sent: it's text input, wherever the cursor is. Otherwise the window on
        // screen is where the words go (a flip only looks; Send to stays): `watchedPlace`.
        let override = asked ?? (watcher.fullScreen && watcher.isShowing
            ? SendSelection(target: .frontApp, send: false) : watchedPlace)
        recordingOverride = override
        beginLiveTyping(place: override?.target ?? selection.target)
        #if DEBUG
        // UI tests drive the real button and gestures with a stand-in recognizer
        // (the simulator can't load speech assets).
        if let words = DebugHooks.env["MACROPHONE_SIM_RECORD"] {
            Haptics.micOpen()
            debugSimulateRecording(words)
            return
        }
        #endif
        statusReset?.cancel()
        startError = nil
        let level = effectiveCleanupLevel
        Haptics.micOpen()
        status = .listening
        // The Mac gets the place ready while he talks (Oct 18 2026, the speed pass).
        let place = override?.target ?? selection.target
        if case .app = place, isConnected { client.prepare(place) }
        aheadDone = [:]
        aheadRunning = nil
        // The Mac's sound stops before the mic takes the audio session (it comes back after).
        macAudio.micOpening()
        do {
            try await recorder.start(language: settings.language,
                                     contextualStrings: settings.dictionary,
                                     autoStopAfter: settings.autoStop ? settings.autoStopDelay : nil)
            // The mic can hear now (0.4–0.6 s after the press): a second, lighter tick says go.
            if recorder.phase == .recording { Haptics.press() }
            if level != .off { Cleaner.prewarm(level: level, dictionary: settings.dictionary) }
        } catch let e as Recorder.StartError {
            startError = e
            status = .problem(e.message, openSettings: e.needsSettings)
            Haptics.failed()
            resolveTextWaiters(nil)
        } catch {
            status = .problem("The microphone couldn't start. Try again.", openSettings: false)
            resolveTextWaiters(nil)
        }
    }

    /// The recording is thrown away: nothing is cleaned, sent, queued or kept (Nov 10 2026).
    private var cancelling = false
    func cancelRecording() {
        #if DEBUG
        let simulating = debugSimulating
        #else
        let simulating = false
        #endif
        guard recorder.isActive || simulating else { return }
        cancelling = true
        fixDraft = nil
        heldOutcome = nil
        log.add("recording cancelled")
        stopRecording()
    }

    func stopRecording() {
        #if DEBUG
        if debugSimulating {
            debugSimulating = false
            let text = recorder.transcript
            recorder.endSimulation()
            recordingFinished(.init(raw: text, duration: 14, reason: .user, language: settings.language, segments: 1))
            return
        }
        #endif
        guard recorder.isActive else { return }
        Haptics.micClose()
        recorder.stop(.user)
    }

    // MARK: The landed pill and Undo (Nov 3 2026)

    struct LandedChip: Equatable {
        var id: UUID
        var words: String
        var ok: Bool
        var canUndo = false
        var undoing = false
        var undone = false
        /// Sent after pasting (the pill's paper plane, not the check).
        var sent = false
        /// When the words landed: the undo window runs from here.
        var landedAt = Date()
        /// The pill has had its moment; what's left is the small Undo chip in the same place.
        var compact = false
        /// The chip's last seconds: it fades a little before it goes.
        var fading = false
        /// What landed: words, or a photo / file (confirmed the same way — Nov 7 2026, round 4).
        var kind: Kind = .paste
        /// The photo that went, small, in the pill's glyph's place.
        var thumbnail: UIImage?

        enum Kind { case paste, photo, file, downloads }
        /// Where the paste can still be taken back, for the compact chip's ring.
        var undoUntil: Date { landedAt + AppModel.undoLife }
    }
    /// Where the last words landed, in the status line's place under the mic for a moment
    /// (`LandedPill`), then — for a paste the Mac can take back — the Undo chip in that same
    /// place until the Mac no longer can (Nov 7 2026).
    @Published private(set) var landedChip: LandedChip?
    private var chipTask: Task<Void, Never>?
    /// A photo or file on its way to the Mac: what the pill will show when it lands.
    private var attachmentsInFlight: [UUID: LandedChip] = [:]

    /// The Mac's last paste from here while it still undoes it (`UndoPaste.window`), for the
    /// chip, a shake and History alike; nil once undone, superseded or out of time.
    @Published private(set) var undoable: Undoable?
    struct Undoable: Equatable {
        var id: UUID
        var landedAt: Date
        var appName: String
        var until: Date { landedAt + AppModel.undoLife }
    }
    private var undoableTask: Task<Void, Never>?

    /// How long after a landing the phone offers Undo: a breath under the Mac's own window, so
    /// an ask never arrives just too late. DEBUG `MACROPHONE_UNDO_LIFE=<s>` shortens it for a test.
    nonisolated static var undoLife: TimeInterval {
        #if DEBUG
        if let s = DebugHooks.env["MACROPHONE_UNDO_LIFE"].flatMap(Double.init) { return s }
        #endif
        return UndoPaste.window - 2
    }
    /// The pill's moment, before it becomes the chip (or goes).
    static let pillHold: TimeInterval = 2.2
    /// The chip fades for its last seconds.
    static let chipFade: TimeInterval = 5

    private func showChip(_ c: LandedChip, for seconds: Double? = nil) {
        landedChip = c
        chipTask?.cancel()
        chipTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64((seconds ?? Self.pillHold) * 1e9))
            guard !Task.isCancelled, let self else { return }
            guard seconds == nil, c.canUndo, self.canUndo(c.id) else { self.landedChip = nil; return }
            self.landedChip?.compact = true
            let fadeAt = c.landedAt + Self.undoLife - Self.chipFade
            try? await Task.sleep(until: .now + .seconds(max(0, fadeAt.timeIntervalSinceNow)))
            guard !Task.isCancelled else { return }
            self.landedChip?.fading = true
            try? await Task.sleep(until: .now + .seconds(max(0, (c.landedAt + Self.undoLife).timeIntervalSinceNow)))
            guard !Task.isCancelled else { return }
            self.landedChip = nil
        }
    }

    /// A landing the Mac can take back: remembered until it can't (the chip, a shake, History).
    private func rememberUndoable(_ u: Undoable?) {
        undoableTask?.cancel()
        undoable = u
        guard let u else { return }
        undoableTask = Task { @MainActor [weak self] in
            try? await Task.sleep(until: .now + .seconds(max(0, u.until.timeIntervalSinceNow)))
            guard !Task.isCancelled, self?.undoable?.id == u.id else { return }
            self?.undoable = nil
        }
    }

    /// This dictation is the Mac's last paste from here and still within its undo window.
    func canUndo(_ id: UUID) -> Bool {
        guard let u = undoable, u.id == id else { return false }
        return Date() < u.until
    }

    /// Undo: the Mac takes the paste back (⌘Z in that app). One path for the chip, a shake and
    /// History; refused once the window has passed.
    @discardableResult
    func undo(id: UUID) -> Bool {
        guard canUndo(id), client.undoPaste(id) else { return false }
        Haptics.press()
        log.add("undo asked \(Int(Date().timeIntervalSince(undoable?.landedAt ?? Date())))s after the landing")
        rememberUndoable(nil)
        var c = landedChip?.id == id ? landedChip! : LandedChip(id: id, words: "", ok: true)
        c.undoing = true
        c.canUndo = false
        c.compact = false
        c.fading = false
        if c.words.isEmpty, let it = item(id), let l = it.landed { c.words = l.chipWords }
        showChip(c, for: 4)
        return true
    }

    /// The pill's Undo (kept for the hooks).
    func undoLanded() { if let c = landedChip { undo(id: c.id) } }

    private func recordingStartedHidesChip() { chipTask?.cancel(); landedChip = nil }

    // MARK: Fix a word before it goes (Nov 3 2026)

    /// Words fixed while they were being said (`WordFixes`): put into the final words before
    /// cleanup and sending.
    @Published private(set) var wordFixes: [WordFix] = []
    /// The word being fixed now (its card is up).
    @Published private(set) var fixDraft: WordFix?
    /// The mic closed while a word was being fixed: the words wait for the fix.
    private var heldOutcome: Recorder.Outcome?

    /// A settled word tapped: its card, with what it was (or what it was fixed to).
    func beginFix(_ index: Int) {
        let settled = recorder.words.parts.settled
        let ranges = WordFixes.words(settled)
        guard ranges.indices.contains(index) else { return }
        let original = (settled as NSString).substring(with: ranges[index])
        Haptics.pick()
        fixDraft = wordFixes.first { $0.index == index } ?? WordFix(index: index, original: original, replacement: original)
    }

    /// The fix made (empty takes the word out); `remember` adds it to the Dictionary, so the
    /// recognizer hears it right next time.
    func commitFix(_ replacement: String, remember: Bool = false) {
        guard var f = fixDraft else { return }
        f.replacement = replacement.trimmingCharacters(in: .whitespacesAndNewlines)
        wordFixes.removeAll { $0.index == f.index }
        if f.replacement != f.original { wordFixes.append(f) }
        if remember, !f.replacement.isEmpty, !settings.dictionary.contains(f.replacement) { settings.dictionary.append(f.replacement) }
        log.add("word fixed\(f.replacement.isEmpty ? " (taken out)" : "")\(remember ? ", added to the dictionary" : "")")
        fixDraft = nil
        releaseHeldWords()
    }

    func cancelFix() {
        fixDraft = nil
        releaseHeldWords()
    }

    private func releaseHeldWords() {
        guard let o = heldOutcome else { return }
        heldOutcome = nil
        recordingFinished(o)
    }

    private func recordingFinished(_ o: Recorder.Outcome) {
        if cancelling {
            cancelling = false
            takeBackLiveTyping("cancelled")
            wordFixes = []
            recordingOverride = nil
            resolveTextWaiters(nil)
            status = .notice("Cancelled — nothing was sent")
            scheduleStatusReset(after: 2.5)
            return
        }
        // A word's card is up: the words wait until it's done.
        if fixDraft != nil {
            heldOutcome = o
            log.add("words held for a fix")
            return
        }
        let raw = WordFixes.apply(wordFixes, to: o.raw.trimmingCharacters(in: .whitespacesAndNewlines))
        guard !raw.isEmpty else {
            takeBackLiveTyping("nothing to send")
            if o.reason == .recognizerFailed {
                status = .problem("Speech recognition couldn't start on this \(Device.name). Try again in a moment.", openSettings: false)
                Haptics.failed()
            } else if o.duration < 0.4, !o.reason.isEarly {
                status = .ready   // a brush of the button — ignored, no item
            } else {
                status = o.reason.isEarly ? .notice("Stopped early — nothing was heard") : .nothingHeard
                scheduleStatusReset(after: 4)
            }
            recordingOverride = nil
            resolveTextWaiters(nil)
            return
        }
        #if DEBUG
        if Recorder.audioFile != nil {
            // A test file stood in for the mic: show what was heard, send nothing.
            log.add("test file heard: \(raw.split(separator: " ").count) words")
            status = .notice(raw)
            return
        }
        #endif
        processing = true
        // Where these words go is decided now, while this recording's place still stands (the next
        // recording may set its own before the task below runs).
        let route = route(for: raw)
        recordingOverride = nil
        // Typed live: the same id as its pieces, and how many went, so the Mac puts them right
        // (and a recovered copy after a kill is reconciled, not pasted twice).
        let live = typist.flatMap { $0.typedAny ? $0 : nil }
        typist = nil
        let id = live?.id ?? UUID()
        let livePieces = live?.seq
        if let live { typedLive.insert(id); log.add("live: \(live.seq) pieces, \(live.characters) characters typed, \(live.deleted) taken back") }
        if let mac = client.activeMac {
            inFlightWords.append(Dictation(id: id, raw: route.body, language: o.language, target: route.target, send: route.send,
                                           targetSpoken: route.spokenTarget ? true : nil, stoppedEarly: o.reason.isEarly,
                                           duration: o.duration, sourceDevice: settings.deviceName, livePieces: livePieces),
                                 delayed: true, mac: mac.id)
        }
        Task { await finish(id: id, raw: raw, route: route, outcome: o, livePieces: livePieces) }
    }

    private func finish(id: UUID, raw: String, route: Route, outcome o: Recorder.Outcome, livePieces: Int? = nil) async {
        processing = true
        inFlight += 1
        defer { if polishHold == nil { processing = false }; inFlight -= 1 }
        let level = effectiveCleanupLevel
        log.add("target: \(Self.kind(route.target))\(route.send ? " + send" : "")\(route.spoken != nil ? " (said)" : "")")
        // The prefix is only for the phone: what's cleaned and sent starts after it.
        var cleaned: String?
        var partial = false
        if level != .off {
            status = .cleaning
            recorder.words.polishing = true
            let t0 = Date()
            // Cleaned during a pause, with nothing said after it: no wait at all.
            let ahead = await cleanedAhead(route.body, level: level, language: o.language)
            if ahead != nil { log.add("cleanup \(level.rawValue): ready from the pause") }
            let result: CleanupResult?
            if let ahead { result = ahead } else { result = await Self.cleanWithDeadline(route.body, level: level, dictionary: settings.dictionary, language: o.language) }
            aheadDone = [:]
            aheadRunning = nil
            cleaned = result?.cleaned
            partial = result?.skipped == "partial"
            let outcome = result == nil ? "timed out, kept raw" : (cleaned == nil ? "kept raw (\(result?.skipped ?? "unchanged"))" : (partial ? "partly applied (deadline)" : "applied"))
            log.add("cleanup \(level.rawValue): \(outcome) in \(Int(Date().timeIntervalSince(t0) * 1000))ms, \(route.body.count) chars")
        }
        #if DEBUG
        // A stand-in edit the simulator can show (no model there): "so um i think" → "So I think."
        if DebugHooks.env["MACROPHONE_FAKE_EDIT"] == "1" {
            // (MACROPHONE_FAKE_EDIT_WAIT=<s>: the model's thinking time, to see the words shimmer.)
            if let wait = DebugHooks.env["MACROPHONE_FAKE_EDIT_WAIT"].flatMap(Double.init) { try? await Task.sleep(nanoseconds: UInt64(wait * 1e9)) }
            cleaned = DebugHooks.fakeEdit(route.body)
        }
        #endif
        let cleanupRan = cleaned != nil
        if cleaned == nil, route.body != raw { cleaned = route.body }
        // Every dictation carries where it goes, so the Mac routes each one exactly (a sync race
        // can't misroute it).
        let d = Dictation(id: id, raw: raw, cleaned: cleaned, cleanupLevel: cleanupRan ? level : .off, language: o.language,
                          target: route.target, send: route.send, targetSpoken: route.spokenTarget ? true : nil,
                          stoppedEarly: o.reason.isEarly, duration: o.duration, sourceDevice: settings.deviceName,
                          livePieces: livePieces)
        #if DEBUG
        routeProbe = "target=\(route.target.storageKey) send=\(route.send ? 1 : 0) cleanup=\(level.rawValue) said=\(route.spokenTarget ? 1 : 0) text=\(d.text)"
            + (level == .custom ? " | instructions=\(CleanupPrompts.customInstructions.prefix(80).replacingOccurrences(of: "\n", with: " "))" : "")
        #endif
        history.add(HistoryItem(dictation: d, delivery: .sending, partialCleanup: partial ? true : nil, spokenPrefix: route.spoken))
        refreshHistory()
        // The words leave the transcript for their place (Delight, Nov 8 2026).
        recorder.words.polishing = false
        if cleanupRan, d.text != route.body, sceneActive, !UIAccessibility.isReduceMotionEnabled {
            // Cleanup changed them: its words are wiped in over the heard ones, seen for a moment,
            // and then they go (Dec 8 2026). Nothing waits for it — they're on their way to the
            // Mac meanwhile, and a landing that beats the flight is caught when it ends.
            recorder.words.showCleaned(d.text)
            Delight.shared.wordsWaiting()
            let hold = UUID()
            polishHold = hold
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 620_000_000)
                Delight.shared.wordsLeaving(d.text, target: route.target, waited: true)
                guard self.polishHold == hold else { return }
                self.polishHold = nil
                if self.inFlight == 0 { self.processing = false }
            }
        } else {
            polishHold = nil
            Delight.shared.wordsLeaving(d.text, target: route.target)
            processing = false
        }
        resolveTextWaiters(d.text)
        await deliver(d, resend: false)
        if o.reason == .hardCap { status = .notice("Stopped at 10:00, the limit for one dictation — it was sent") }
    }

    // MARK: Type as I speak (Nov 10 2026)

    /// This recording's words typed on the Mac as they settle (nil = not typing live).
    private var typist: LiveTypist?
    /// Dictations that were typed live (no Undo for them: History, the pill and a shake agree).
    private var typedLive: Set<UUID> = []
    /// The next recording was started by Siri / Shortcuts / the Action Button.
    private var startedByIntent = false

    /// A recording starts: type it live if he asked for it and this Mac can, and the words go to an
    /// app or where he's typing (never the Clipboard), and he started it here.
    private func beginLiveTyping(place: TargetRef) {
        typist = nil
        let byIntent = startedByIntent
        startedByIntent = false
        var on = settings.typeAsISpeak
        #if DEBUG
        if let v = DebugHooks.env["MACROPHONE_TYPE_LIVE"] { on = v == "1" }
        #endif
        guard on else { return }
        let queued = client.activeMac.map { queue.hasEntries(for: $0.id) } ?? true
        let why: String? = byIntent ? "started by a shortcut" : place == .clipboard ? "the Clipboard"
            : !isConnected ? "not connected" : !client.macTypesLive ? "the Mac can't" : queued ? "earlier dictations queued" : nil
        if let why { log.add("live: not this time (\(why))"); return }
        typist = LiveTypist(id: UUID(), target: place)
    }

    /// The settled words changed while recording: the next piece, if there is one.
    private func typeLive(_ settled: String) {
        guard var t = typist, !t.stoodDown, recorder.isActive else { return }
        defer { typist = t }
        // A word's card is up: what's typed waits for the end (the fix goes in with the cleanup).
        if fixDraft != nil { t.standDown(); log.add("live: stood down for a word's card"); return }
        let r = route(for: settled.trimmingCharacters(in: .whitespacesAndNewlines))
        // An app's name said first picks another place: nothing more goes here.
        if r.target != t.target { t.standDown(); log.add("live: stood down — the place changed by voice"); return }
        guard let p = t.next(settled: r.body) else { return }
        if !client.sendLivePiece(p) { t.standDown(); log.add("live: stood down — the link went") }
    }

    /// The recording was thrown away (or heard nothing): the Mac takes back what it typed for it.
    private func takeBackLiveTyping(_ why: String) {
        guard var t = typist else { return }
        typist = nil
        guard t.typedAny else { return }
        let ok = client.sendLivePiece(t.cancelPiece())
        log.add("live: \(why) — \(ok ? "the Mac takes back" : "couldn't reach the Mac to take back") \(t.characters - t.deleted) characters")
    }

    // MARK: Cleanup while you talk (Oct 18 2026, the speed pass)

    /// Cleanups done during the pauses, by what they cleaned (the level, words and language too).
    private var aheadDone: [String: CleanupResult] = [:]
    /// The one running now, and what it's cleaning.
    private var aheadRunning: (key: String, task: Task<CleanupResult?, Never>)?

    private func aheadKey(_ body: String, _ level: CleanupLevel, _ language: String) -> String {
        "\(level.rawValue)|\(language)|\(settings.dictionary.joined(separator: ","))|\(body)"
    }

    /// A pause while recording: clean what's been said so far, one at a time (a newer pause waits
    /// for the running one rather than racing the model).
    private func cleanAhead(_ settled: String) {
        guard recorder.phase == .recording || recorder.phase == .starting else { return }
        let level = effectiveCleanupLevel
        guard level != .off, cleanupAvailability.isAvailable else { return }
        let body = route(for: settled.trimmingCharacters(in: .whitespacesAndNewlines)).body
        guard !body.isEmpty else { return }
        let key = aheadKey(body, level, settings.language)
        guard aheadDone[key] == nil, aheadRunning?.key != key else { return }
        let previous = aheadRunning?.task
        let dictionary = settings.dictionary, language = settings.language
        let task = Task<CleanupResult?, Never> { [weak self] in
            _ = await previous?.value
            let r = await Self.cleanWithDeadline(body, level: level, dictionary: dictionary, language: language)
            await MainActor.run {
                guard let self else { return }
                if let r { self.aheadDone[key] = r }
                if self.aheadRunning?.key == key { self.aheadRunning = nil }
            }
            return r
        }
        aheadRunning = (key, task)
    }

    /// What a pause already cleaned for exactly these words, waiting for it if it's still running.
    private func cleanedAhead(_ body: String, level: CleanupLevel, language: String) async -> CleanupResult? {
        let key = aheadKey(body, level, language)
        if let done = aheadDone[key] { return done }
        if let running = aheadRunning, running.key == key { return await running.task.value }
        return nil
    }

    /// Cleanup never holds a dictation hostage. The budget is 8 s plus a second per 120
    /// characters, at most 60 s (a 10-minute dictation is ~9,000 characters; the model does
    /// ~150–220 a second). `Cleaner` cleans chunk by chunk and never starts one it can't finish
    /// in time, so a long dictation comes back partly cleaned rather than not at all.
    static func cleanupBudget(characters: Int) -> TimeInterval {
        #if DEBUG
        if let b = DebugHooks.env["MACROPHONE_CLEANUP_BUDGET"].flatMap(Double.init) { return b }
        #endif
        return min(8 + Double(characters) / 120, 60)
    }

    /// Returns nil only if the model overran the deadline by the safety margin (a hung call).
    private static func cleanWithDeadline(_ raw: String, level: CleanupLevel, dictionary: [String], language: String) async -> CleanupResult? {
        #if DEBUG
        // The simulator may not have Apple's model: a stand-in that reports what the real one was told.
        if DebugHooks.env["MACROPHONE_FAKE_CLEANUP"] == "1" { return DebugHooks.fakeClean(raw, level: level, dictionary: dictionary) }
        #endif
        let budget = cleanupBudget(characters: raw.count)
        let deadline = Date().addingTimeInterval(budget)
        // Unstructured on purpose: a task group would wait for a model call that won't cancel.
        return await withCheckedContinuation { (c: CheckedContinuation<CleanupResult?, Never>) in
            let once = ResumeOnce(c)
            Task.detached { once.resume(await Cleaner.clean(raw, level: level, dictionary: dictionary, language: language, deadline: deadline)) }
            Task.detached {
                try? await Task.sleep(nanoseconds: UInt64((budget + 5) * 1e9))
                once.resume(nil)
            }
        }
    }

    // MARK: Delivery

    private func deliver(_ d: Dictation, resend: Bool) async {
        // Answered or queued by the time this returns: either way the words are safe elsewhere.
        defer { inFlightWords.remove(d.id) }
        guard let mac = client.activeMac else {
            UIPasteboard.general.string = d.text
            updateItem(d.id) { $0.delivery = .copiedOnPhone; $0.deliveredAt = Date() }
            status = .copiedOnPhone
            Haptics.landed()
            log.add("not paired: copied on iPhone")
            bumpPulse()
            return
        }
        if queue.hasEntries(for: mac.id) {
            // Keep the order: anything spoken earlier for this Mac goes first.
            queue.append(d, delayed: true, mac: mac.id)
            updateItem(d.id) { $0.delivery = .queued; $0.wasDelayed = true }
            if isConnected { flushQueue() } else { setQueuedStatus() }
            return
        }
        status = .sending(mac: mac.name, to: routeNote(d.id))
        updateItem(d.id) { $0.delivery = .sending; $0.macName = mac.name }
        do {
            let ack = try await client.send(d, delayed: false, to: mac.id, timeout: client.isConnected ? 8 : 4)
            apply(ack, to: d.id, macName: mac.name, late: false)
        } catch {
            log.add("send failed (\(String(describing: error))), queued")
            queue.append(d, delayed: true, mac: mac.id)
            updateItem(d.id) { $0.delivery = .queued; $0.wasDelayed = true }
            setQueuedStatus()
            retryQueueSoon()
        }
    }

    /// A send that failed with the link still up (the Mac slow to answer, a stalled connection the
    /// phone hasn't noticed yet) is tried again by itself: before, what was queued then waited for
    /// the next connect or the next dictation — "Queued" under a Mac that reads connected.
    private var queueRetry: Task<Void, Never>?
    private func retryQueueSoon() {
        queueRetry?.cancel()
        queueRetry = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 6_000_000_000)
            guard !Task.isCancelled, let self, self.isConnected, !self.queue.isEmpty else { return }
            self.flushQueue()
        }
    }

    /// Dictations the last run never finished with (the app was killed mid-cleanup or mid-send):
    /// queued for their Mac as they were said. The Mac drops one it already has (same id).
    private func recoverInFlightWords() {
        let lost = inFlightWords.entries
        guard !lost.isEmpty else { return }
        for e in lost where !queue.contains(e.id) {
            queue.append(e.dictation, delayed: true, mac: e.macID)
            if item(e.id) != nil {
                updateItem(e.id) { $0.delivery = .queued; $0.wasDelayed = true }
            } else {
                var h = HistoryItem(dictation: e.dictation, delivery: .queued)
                h.wasDelayed = true
                history.add(h)
            }
        }
        inFlightWords.removeAll()
        refreshHistory()
        log.add("\(lost.count) dictation\(lost.count == 1 ? "" : "s") from the last run recovered into the queue")
    }

    private func setQueuedStatus() {
        status = .queued
        Haptics.caution()
        bumpPulse()
    }

    private func apply(_ ack: LinkClient.Ack, to id: UUID, macName: String, late: Bool) {
        let isLatest = latest?.id == id
        switch ack.outcome {
        case .delivered:
            updateItem(id) { $0.delivery = .delivered; $0.detail = ack.detail; $0.macName = macName; $0.deliveredAt = Date() }
            // The ack only says the Mac has it: the ✓ waits for where it landed.
            if isLatest || !late {
                if item(id)?.landing != nil { showLanding(id, late: late) }
                else { awaitLanding(id, mac: macName, late: late, ackDetail: ack.detail) }
            }
        case .duplicate:
            updateItem(id) { $0.delivery = .duplicate; $0.macName = macName }
            if isLatest || !late { status = .duplicate; Haptics.landed() }
        case .failed:
            updateItem(id) { $0.delivery = .failed; $0.detail = ack.detail; $0.macName = macName }
            if isLatest || !late { status = .failed(mac: macName, detail: ack.detail); Haptics.failed() }
        }
        log.add("ack \(ack.outcome.rawValue)\(late ? " (from queue)" : "")")
        bumpPulse()
    }

    /// How long a queued dictation still counts as the one just made (pasted and sent as asked).
    static let freshFor: TimeInterval = 120

    /// Sends everything queued for the active Mac, oldest first, marked delayed once stale. Stops at the
    /// first failure. What's queued for another Mac waits until that one is active again.
    func flushQueue() {
        guard !flushing, isConnected, let mac = client.activeMac, queue.hasEntries(for: mac.id) else { return }
        flushing = true
        Task {
            defer { flushing = false }
            log.add("sending \(queue.entries(for: mac.id).count) queued")
            while let e = queue.entries(for: mac.id).first {
                if latest?.id == e.id { status = .sending(mac: mac.name, to: routeNote(e.id)) }
                updateItem(e.id) { $0.delivery = .sending }
                do {
                    // "Delayed" is for words that sat a while: the Mac only copies those, never
                    // pastes or sends them by surprise. A retry moments after a blip is still the
                    // dictation he just made — it goes where he sent it (Nov 9 2026: before, one
                    // dropped packet away from home turned "send to Claude" into a silent copy).
                    let stale = Date().timeIntervalSince(e.dictation.createdAt) > Self.freshFor
                    let ack = try await client.send(e.dictation, delayed: stale, to: mac.id, timeout: 8)
                    queue.remove(e.id)
                    if !stale { updateItem(e.id) { $0.wasDelayed = false } }
                    apply(ack, to: e.id, macName: mac.name, late: stale)
                } catch {
                    queue.markAttempt(e.id)
                    updateItem(e.id) { $0.delivery = .queued }
                    if latest?.id == e.id { status = .queued }
                    log.add("queued send failed again (\(String(describing: error)))")
                    retryQueueSoon()
                    break
                }
            }
        }
    }

    /// Same id, so the Mac knows it's a resend and answers "duplicate" if it already has it.
    func resend(_ item: HistoryItem) {
        Task {
            if queue.contains(item.id) {
                if isConnected { flushQueue() } else { status = .queued }
                return
            }
            await deliver(item.dictation, resend: true)
        }
    }

    func copy(_ item: HistoryItem, cleaned: Bool) {
        UIPasteboard.general.string = item.text(cleaned: cleaned)
    }

    private func bumpPulse() { pulse &+= 1 }

    // MARK: Where it landed

    private func item(_ id: UUID) -> HistoryItem? {
        historyItems.first(where: { $0.id == id }) ?? (latest?.id == id ? latest : nil)
    }

    /// "Sending to Claude…" until the Mac says where it landed, or the wait runs out.
    private func awaitLanding(_ id: UUID, mac: String, late: Bool, ackDetail: String?) {
        landingWait?.cancel()
        awaitingLanding = (id, mac, late, ackDetail)
        status = .landing(mac: mac, to: routeNote(id))
        landingWait = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(Self.landingTimeout * 1e9))
            guard !Task.isCancelled, let self, let w = self.awaitingLanding, w.id == id else { return }
            self.awaitingLanding = nil
            if self.macReportsLandings {
                self.updateItem(id) { $0.landingUnconfirmed = true }
                if !self.recorder.isActive { self.status = .unconfirmed(mac: mac); Haptics.caution() }
                self.log.add("no landing within \(Int(Self.landingTimeout))s")
            } else if !self.recorder.isActive {
                // A Mac that never reports landings (an older version): the ack's own words, as before.
                self.status = .delivered(mac: mac, detail: ackDetail, late: late, to: self.routeNote(id))
                Haptics.landed()
            }
            self.bumpPulse()
        }
    }

    /// The landing on record for this dictation, on the status line.
    private func showLanding(_ id: UUID, late: Bool) {
        guard let it = item(id), let result = it.landing else { return }
        landingWait?.cancel()
        awaitingLanding = nil
        let l = Landing(result: result, detail: it.landingDetail ?? "", target: it.dictation.target, to: routeNote(id), late: late)
        // Sent into a chat: its answer will come as a notification — the moment to ask for them
        // (once) and make sure they can reach a closed app (Nov 8 2026).
        if result == .sent, settings.chatAnswers { Task { await AgentAlerts.shared.sentToChat() } }
        guard !recorder.isActive else { return }   // the next one is being spoken: History has it
        status = .landed(l)
        if l.isSuccess { Haptics.landed() } else { Haptics.failed() }
        if l.isSuccess {
            // Every landing is the Mac's newest paste: the one before can't be taken back any more.
            // Typed live: many keystrokes, which one ⌘Z can't take back — no Undo offered.
            let canUndo = result == .pasted && !late && client.macCanUndo && !typedLive.contains(id)
            let now = Date()
            rememberUndoable(canUndo ? Undoable(id: id, landedAt: now, appName: l.chipWords.replacingOccurrences(of: "Pasted into ", with: "")) : nil)
            showChip(LandedChip(id: id, words: l.chipWords, ok: true, canUndo: canUndo, sent: result == .sent, landedAt: now))
            pillSaidIt = true
            Delight.shared.landed(id: id, text: it.dictation.text, sent: result == .sent, history: historyItems)
        } else {
            rememberUndoable(nil)
            Delight.shared.missed()
        }
        bumpPulse()
        // Sent into an app: show its window, so the answer can be read (and approved) from here.
        // (Not in full screen: the words went where he's looking already.)
        if result == .sent, settings.watchAfterSending, !watcher.fullScreen, let t = it.dictation.target, t != .clipboard, sceneActive {
            watcher.follow(t)
        }
    }

    /// This Mac has told the phone where a dictation landed before (so silence means something).
    private var macReportsLandings: Bool {
        guard let mac = client.activeMac else { return false }
        #if DEBUG
        if DebugHooks.env["MACROPHONE_LANDINGS"] == "ignore-old" { return false }
        #endif
        return UserDefaults.standard.bool(forKey: "landing.reports.\(mac.id.uuidString)")
    }

    private func scheduleStatusReset(after seconds: Double) {
        statusReset?.cancel()
        statusReset = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1e9))
            guard !Task.isCancelled, let self, !self.recorder.isActive else { return }
            self.status = .ready
        }
    }

    // MARK: History

    private func updateItem(_ id: UUID, _ change: (inout HistoryItem) -> Void) {
        guard var item = historyItems.first(where: { $0.id == id }) ?? (latest?.id == id ? latest : nil) else { return }
        change(&item)
        history.update(item)
        refreshHistory()
    }

    private func refreshHistory() {
        historyItems = history.all
        latest = history.latest
    }

    func setHistoryEnabled(_ on: Bool) {
        settings.historyEnabled = on
        history.isEnabled = on
        refreshHistory()
        log.add("history \(on ? "on" : "off")")
    }

    func clearHistory() {
        history.clear()
        refreshHistory()
        log.add("history cleared")
    }

    func deleteHistoryItem(_ id: UUID) {
        history.remove(id)
        refreshHistory()
    }

    // MARK: Pairing

    func handleURL(_ url: URL) {
        // The Watch widget: macrophone://watch?target=app:<bundleID>#<window> watches that app's
        // window (and sends there); macrophone://open just opens the app.
        if url.scheme == "macrophone", url.host == "open" { return }
        if url.scheme == "macrophone", url.host == "watch" {
            let id = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "target" }?.value
            guard let id, let sel = intentSelection(id, name: nil) else { return }
            sheet = nil
            log.add("widget: watching an app")
            openAttention(sel.target)
            return
        }
        guard let invite = PairingInvite(url: url) else {
            log.add("ignored a link that isn't a pairing link")
            return
        }
        if !showOnboarding { sheet = .pairing }
        Task { await pair(invite) }
    }

    func pair(_ invite: PairingInvite) async {
        pairing = .connecting(invite.macName)
        networkExplained = true
        log.add("pairing by QR")
        do {
            let peer = try await client.pair(invite: invite)
            pairingSucceeded(peer)
        } catch {
            pairingFailed(error)
        }
    }

    func pairWithCode(_ mac: DiscoveredMac) async {
        pairing = .connecting(mac.name)
        log.add("pairing by code")
        do {
            let peer = try await client.pairWithCode(mac) { [weak self] code in
                self?.pairing = .showingCode(code, mac.name)
            }
            pairingSucceeded(peer)
        } catch {
            pairingFailed(error)
        }
    }

    private func pairingSucceeded(_ peer: PairedPeer) {
        // The Mac just paired is the active one (the link made it so).
        if watcher.isOpen { watcher.close() }
        adoptMac(client.activeMac ?? peer)
        pairing = .paired(peer.name)
        Haptics.landed()
        if !queue.isEmpty { log.add("paired with \(queue.count) waiting") }
    }

    /// The last pairing failed for a reason the local network permission could explain.
    @Published private(set) var pairingMayNeedLocalNetwork = false

    private func pairingFailed(_ error: Error) {
        let mac: String
        if case .connecting(let name) = pairing { mac = name } else if case .showingCode(_, let name) = pairing { mac = name } else { mac = "your Mac" }
        let reach = "Couldn't reach \(mac). Keep Macrophone open on your Mac, with both on the same Wi-Fi, then try again."
        let message: String
        switch error as? LinkError {
        case .macNotFound?, .timedOut?, .connectionFailed?:
            message = reach
            pairingMayNeedLocalNetwork = true
        case let e?:
            message = e.userMessage
            pairingMayNeedLocalNetwork = false
        case nil:
            message = reach
            pairingMayNeedLocalNetwork = true
        }
        pairing = .failed(message)
        log.add("pairing failed: \(String(describing: error))")
        Haptics.failed()
    }

    func resetPairing() { pairing = .idle; pairingMayNeedLocalNetwork = false }

    /// Forget the active Mac.
    func unpair() async {
        guard let mac = client.activeMac else { return }
        await unpair(mac.id)
    }

    /// Forget one paired Mac (telling it, if it's the connected one). Forgetting the active
    /// one hands over to the most recently paired of the rest.
    func unpair(_ id: UUID) async {
        guard pairedMacs.contains(where: { $0.id == id }) else { return }
        // Decided before the link moves on (its state change refreshes `pairedMac` meanwhile).
        let wasActive = pairedMac?.id == id
        if wasActive, watcher.isOpen { watcher.close() }
        await client.unpair(id)
        WakeOnLAN.forget(id)
        forgetMac(id, wasActive: wasActive)
    }

    /// Settings › Away from home: keep one typed address for the paired Mac (empty clears it).
    /// False when the words aren't an address.
    @discardableResult
    func setTypedAddress(_ text: String) -> Bool {
        guard let mac = client.activeMac else { return false }
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.isEmpty {
            client.setTypedAddress(nil, for: mac.id)
        } else {
            guard let a = RemoteAddressRule.parse(t) else { return false }
            client.setTypedAddress(a, for: mac.id)
        }
        remoteAddresses = client.remoteAddresses
        refreshMacs()
        return true
    }

    /// The one address typed here, if any.
    var typedAddress: RemoteAddress? { remoteAddresses.first { $0.source == .typed } }
    /// What the Mac itself said (its Tailscale address first).
    var macToldAddresses: [RemoteAddress] { remoteAddresses.filter { $0.source == .mac } }

    /// A Mac is gone from this phone (forgotten here, or it forgot us): what was kept for it
    /// goes too. If it was the active one, the screens take on the next (or none).
    private func forgetMac(_ id: UUID, wasActive: Bool) {
        settings.forget(mac: id)
        try? FileManager.default.removeItem(at: AppFiles.targets(for: id))
        WallpaperStore.forget(id)
        QuickActions.forget(mac: id)
        // Anything still waiting for it can't reach it now; it stays in history with Copy.
        for e in queue.entries(for: id) { updateItem(e.id) { $0.delivery = .failed; $0.detail = "Unpaired before it was sent" } }
        queue.removeAll(for: id)
        if wasActive {
            adoptMac(client.activeMac)
            status = .ready
        } else {
            refreshMacs()
        }
    }

    func renameDevice(_ name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != settings.deviceName else { return }
        settings.deviceName = String(trimmed.prefix(40))
        client.stop()
        client = Self.makeClient(store: pairingStore, name: settings.deviceName, log: log)
        client.delegate = self
        macAudio.attach(client)
        if sceneActive, networkExplained || isPaired { client.start() }
        log.add("device renamed")
    }

    /// Picks where dictations go (Paste or Paste & send as last used there). Applies to the next
    /// dictation — or the one being recorded — and goes to the Mac at once.
    // MARK: Open an app

    /// The apps installed on the Mac (Open an app), newest answer from the Mac.
    @Published private(set) var macApps: [MacApp] = []
    @Published private(set) var macAppsLoaded = false
    /// Apps opened from here in the last moments (they count as open until their window shows).
    private var justOpened: [String: Date] = [:]

    /// Opened from here moments ago and not in the list yet.
    func isOpening(_ bundleID: String) -> Bool {
        guard let t = justOpened[bundleID] else { return false }
        return Date().timeIntervalSince(t) < 20
    }

    /// Ask the Mac for its apps (the sheet opened).
    func requestMacApps() {
        if !client.listApps() { macAppsLoaded = true }
    }

    /// Open an app on the Mac, bring it forward, and send there from now on. Its window takes the
    /// view's shape when it shows here, as every window does (Oct 31 2026).
    func openOnMac(_ app: MacApp) {
        guard client.openApp(app.bundleID) else {
            explain("Your Mac isn't connected — open \(app.name) when it is")
            Haptics.caution()
            return
        }
        Haptics.press()
        justOpened[app.bundleID] = Date()
        pick(.app(bundleID: app.bundleID, windowKey: nil, name: app.name))
        explain("Opening \(app.name) on your Mac", for: 6)
        log.add("asked the Mac to open an app")
    }

    /// The watched window closed (on the Mac, or from here) and the window view has gone: the
    /// status line says so, and Send to stops pointing at a window that isn't there — the app,
    /// when it still has another window open; else Where I'm typing.
    private func windowClosed(_ name: String, _ target: TargetRef?) {
        explain("Closed \(name)", for: 3.2)
        guard let target, target == settings.selection.target || target.bundleID == settings.selection.target.bundleID,
              case let .app(bundleID, windowKey, appName) = target else { refreshTargets(); return }
        let another = liveTargets.first { $0.bundleID == bundleID && $0.windowKey != windowKey }
        if windowKey != nil, another != nil {
            pick(.app(bundleID: bundleID, windowKey: nil, name: appName))
        } else {
            pick(.frontApp)
        }
        refreshTargets()
        log.add("send to: the watched window closed")
    }

    /// The watched app isn't running on the Mac (Nov 7 2026) — the list of open apps here was old
    /// — and the window view has gone: the app leaves the list at once (so the desktop's card, the
    /// Duo's glance and the tiles say it isn't open, with Open ‹App›, and nothing reopens it), the
    /// Mac is asked for the real list, and the status line says so. Send to stays as it was: a
    /// dictation to an app that isn't open is copied, as ever.
    private func watchedAppNotOpen(_ name: String, _ target: TargetRef?) {
        explain("\(name) isn't open on your Mac", for: 3.2)
        if let bid = target?.bundleID, liveTargets.contains(where: { $0.bundleID == bid }) {
            liveTargets.removeAll { $0.bundleID == bid }
            saveTargets(liveTargets)
        }
        // Not `targetsCurrent` yet (the folded launch): the list just corrected stands for the Mac's.
        if isConnected { targetsCurrent = true }
        refreshTargets()
        log.add("watch: the app isn't open on the Mac — the list of open apps was old")
    }

    /// The Mac can quit apps (a Mac from before Oct 17 2026 can't; the button doesn't show).
    var canQuitApps: Bool { client.canQuitApps }
    /// Asked to quit and not answered yet.
    @Published private(set) var quitting: Set<String> = []

    /// Quit an app on the Mac, the way ⌘Q does — it may ask on the Mac first.
    func quitOnMac(_ app: MacApp) {
        guard client.quitApp(app.bundleID) else {
            explain("Your Mac isn't connected — quit \(app.name) when it is")
            Haptics.caution()
            return
        }
        Haptics.press()
        quitting.insert(app.bundleID)
        explain("Quitting \(app.name) on your Mac", for: 6)
        log.add("asked the Mac to quit an app")
    }

    // MARK: Watching — flipping between windows (Oct 16 2026)

    /// The order the current watch flips in (`watch` = `Watcher.watchCount`).
    private var flipOrder: (watch: Int, order: [TargetRef])?

    /// Every window the Mac can show, in the Dock's order (Nov 7 2026): the apps as `placeOptions`
    /// shows them, each app's windows in the Mac's order — so the edge swipe from Claude goes to
    /// the app beside it in the Dock, not the next title alphabetically. Held steady while a watch
    /// lasts: the order is taken as the watch opens, a window opened meanwhile joins at the end, a
    /// closed one drops, so the next one never moves mid-flip.
    var watchSessions: [LiveTarget] {
        let dock = Self.dockOrder(liveTargets)
        guard watcher.isOpen else { flipOrder = nil; return dock }
        var order = flipOrder?.watch == watcher.watchCount ? flipOrder!.order : []
        let now = Set(dock.map(\.ref))
        order.removeAll { !now.contains($0) }
        for t in dock where !order.contains(t.ref) { order.append(t.ref) }
        flipOrder = (watcher.watchCount, order)
        return order.compactMap { ref in dock.first { $0.ref == ref } }
    }

    /// The Dock's order: one app after another as first seen, its windows together.
    private static func dockOrder(_ targets: [LiveTarget]) -> [LiveTarget] {
        var apps: [String] = [], windows: [String: [LiveTarget]] = [:]
        for t in targets {
            if windows[t.bundleID] == nil { apps.append(t.bundleID) }
            windows[t.bundleID, default: []].append(t)
        }
        return apps.flatMap { windows[$0] ?? [] }
    }

    /// Watch that window. A flip is looking (Nov 7 2026): Send to stays what it was — the Dock's
    /// pick and the desktop's card are untouched, and a dictation while the window shows goes to
    /// it for that recording alone (`watchedPlace`). On the Duo's inner screen the pick is the
    /// window beside Send to (the glance and Show it here follow it), so there the flip picks.
    @discardableResult
    func watchSession(_ t: LiveTarget) -> Bool {
        guard !(watcher.target?.matches(t) ?? false) else { return false }
        Haptics.pick()
        if lastPose.isInner { pick(t.ref) }
        watcher.open(t.ref)
        return true
    }

    /// The window on screen is where the words go: a window in hand that isn't the pick, as the
    /// place for one recording (never the whole screen — its words go to the pick, as ever).
    var watchedPlace: SendSelection? {
        guard watcher.isShowing, let t = watcher.target, !watcher.isDesktop, t != settings.selection.target else { return nil }
        return SendSelection(target: t, send: settings.rememberedSend(for: t))
    }

    /// The next (1) or previous (-1) window, wrapping round. Returns the one it went to.
    @discardableResult
    func watchStep(_ step: Int) -> LiveTarget? {
        let list = watchSessions
        guard list.count > 1 else { return nil }
        let at = watcher.target.flatMap { t in list.firstIndex { t.matches($0) } }
        let t = list[at.map { ($0 + step + list.count) % list.count } ?? 0]
        WindowSwitch.shared.step = step < 0 ? -1 : 1
        return watchSession(t) ? t : nil
    }

    func pick(_ target: TargetRef) {
        setSelection(SendSelection(target: target, send: settings.rememberedSend(for: target)))
        glanceFollowsPick()
    }

    /// Paste only, or paste and press send. Remembered for this target.
    func setSend(_ on: Bool) { setSend(on, for: settings.selection.target) }

    /// For the choice it syncs with the Mac; for an app said first mid-recording it's remembered
    /// for that app and applies to the words being spoken.
    func setSend(_ on: Bool, for target: TargetRef) {
        guard target.canSend else { return }
        if target == settings.selection.target {
            setSelection(SendSelection(target: target, send: on))
        } else {
            objectWillChange.send()
            settings.rememberSend(on, for: target)
        }
    }

    func setSelection(_ s: SendSelection) {
        recordingOverride = nil   // a change made now wins over a Shortcut's pick for this recording
        guard s != settings.selection else { return }
        settings.selection = s
        client.setSelection(s)
        log.add("send to: \(Self.kind(s.target))\(s.send ? " + send" : "")")
    }

    func setCleanupLevel(_ level: CleanupLevel) {
        settings.cleanupLevel = level
        log.add("cleanup: \(level.rawValue)")
    }

    /// The Custom level's instructions, as the person types them (empty = the default, Medium's).
    func setCustomInstructions(_ text: String) {
        guard text != settings.customInstructions else { return }
        settings.customInstructions = text
        // Rebuild the prewarmed session if he's editing while Custom is about to run.
        if recorder.isActive, effectiveCleanupLevel == .custom { Cleaner.prewarm(level: .custom, dictionary: settings.dictionary) }
    }

    /// The instructions Custom will follow (the default until edited).
    var customInstructionsEdited: Bool {
        let t = settings.customInstructions.trimmingCharacters(in: .whitespacesAndNewlines)
        return !t.isEmpty && t != CleanupPrompts.defaultCustomInstructions
    }

    /// For the log: the kind of target, never an app's or window's name.
    static func kind(_ t: TargetRef) -> String {
        switch t {
        case .clipboard: return "clipboard"
        case .frontApp: return "where I'm typing"
        case .app: return "an open app"
        }
    }

    /// Says in the status line what a control change does ("Pastes into Claude, then sends").
    func explain(_ sentence: String, for seconds: Double = 3.2) {
        note = sentence
        noteTask?.cancel()
        noteTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1e9))
            guard !Task.isCancelled else { return }
            self?.note = nil
        }
    }

    /// The picker opened: ask the Mac to look again.
    func refreshTargets() { client.refreshTargets() }

    // MARK: Intents

    /// Opens already recording (Action Button, Siri, Control Center, Shortcuts).
    func startFromIntent(targetID: String?, name: String? = nil) async {
        // A Shortcut / control that names a place sends there this once; empty uses the app's choice.
        let override = targetID.flatMap { intentSelection($0, name: name) }
        sheet = nil
        showOnboarding = false
        guard !recorder.isActive else { return }
        // Siri, Shortcuts, the Action Button: the usual path at the end, never typed live.
        startedByIntent = true
        if UIApplication.shared.applicationState == .active {
            await startRecording(override: override)
        } else {
            recordingOverride = override
            pendingStart = true
            // The scene becomes active a moment after the intent runs; wait for it.
            for _ in 0..<60 where pendingStart {
                try? await Task.sleep(nanoseconds: 100_000_000)
            }
            if pendingStart, UIApplication.shared.applicationState == .active {
                pendingStart = false
                await startRecording(override: override)
            }
        }
    }

    /// Send Text (Shortcuts, Siri): the words go the way a dictation's do — into History, to the
    /// active Mac, queued when it can't be reached — to the place named (else the Send to pick),
    /// sent after pasting as asked (else as set for that place). Never cleaned: they were typed or
    /// already said to Siri. Returns what Siri says back.
    func sendTextFromIntent(_ text: String, targetID: String?, name: String?, send: Bool?) async -> String {
        let body = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !body.isEmpty else { return "There was nothing to send." }
        let sel = targetID.flatMap { intentSelection($0, name: name) } ?? settings.selection
        let pressSend = sel.target.canSend && (send ?? sendSetting(for: sel.target))
        // Run in the background (the app may have been launched just for this): nothing has
        // started the link yet. A moment for it to connect, so it goes now rather than queued.
        if isPaired {
            client.start()
            for _ in 0..<40 where !client.isConnected { try? await Task.sleep(nanoseconds: 150_000_000) }
        }
        let d = Dictation(raw: body, language: settings.language, target: sel.target, send: pressSend,
                          sourceDevice: settings.deviceName)
        history.add(HistoryItem(dictation: d, delivery: .sending))
        refreshHistory()
        log.add("intent: send text, target \(Self.kind(sel.target))\(pressSend ? " + send" : "")")
        await deliver(d, resend: false)
        let place = liveTarget(for: sel.target)?.appName ?? sel.target.displayName
        switch item(d.id)?.delivery {
        case .delivered?, .duplicate?:
            switch sel.target {
            case .clipboard: return "Copied on \(macName)."
            default: return pressSend ? "Sent to \(place)." : "Pasted into \(place)."
            }
        case .queued?: return "\(macName) isn't reachable — it'll go to \(place) when it is."
        case .copiedOnPhone?: return "No Mac is paired, so it's copied on this \(Device.name)."
        case .failed?: return "\(macName) couldn't deliver it to \(place)."
        default: return "Sending it to \(place)."
        }
    }

    /// Records until the person stops (or auto-stop / the limit / an interruption), then
    /// returns what was said — cleaned when cleanup is on.
    /// "clipboard", "front", "app:<bundleID>#<windowKey>" → a one-recording choice. (A control set
    /// to one of the Mac's former automations — "auto:<UUID>" — uses the app's own choice.)
    func intentSelection(_ id: String, name: String?) -> SendSelection? {
        let target: TargetRef
        switch id {
        case TargetEntity.clipboardID: target = .clipboard
        case TargetEntity.frontID: target = .frontApp
        default:
            if id.hasPrefix("app:") {
                let parts = id.dropFirst(4).split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
                let bid = parts.first ?? ""
                let key = parts.count > 1 && !parts[1].isEmpty ? parts[1] : nil
                let live = liveTargets.first { $0.bundleID == bid && $0.windowKey == key }
                target = .app(bundleID: bid, windowKey: key, name: live?.title ?? name ?? bid)
            } else {
                return nil
            }
        }
        return SendSelection(target: target, send: sendSetting(for: target))
    }

    func dictateForIntent() async -> String? {
        await startFromIntent(targetID: nil)
        // Wait for the start to land (permissions, the mic opening).
        for _ in 0..<50 where recorder.phase == .starting { try? await Task.sleep(nanoseconds: 100_000_000) }
        guard recorder.isActive || pendingStart else { return nil }
        return await withTaskCancellationHandler {
            await withCheckedContinuation { (c: CheckedContinuation<String?, Never>) in textWaiters.append(c) }
        } onCancel: {
            Task { @MainActor in AppModel.shared.stopRecording() }
        }
    }

    private func resolveTextWaiters(_ text: String?) {
        let waiters = textWaiters
        textWaiters.removeAll()
        waiters.forEach { $0.resume(returning: text) }
    }

    // MARK: Diagnostics

    func diagnosticsText() -> String {
        var sys = utsname()
        uname(&sys)
        let model = withUnsafePointer(to: &sys.machine) { $0.withMemoryRebound(to: CChar.self, capacity: 1) { String(cString: $0) } }
        let connection: String
        switch linkState {
        case .notPaired: connection = "not paired"
        case .searching: connection = "searching"
        case .connecting: connection = "connecting"
        case .connected: connection = isRemote ? "connected (away from home)" : "connected"
        case .unreachable: connection = "Mac not found"
        }
        return log.export(header: [
            ("App version", "\(Bundle.main.shortVersion) (\(Bundle.main.buildNumber))"),
            ("iOS", UIDevice.current.systemVersion),
            ("Device model", model),
            ("Paired Macs", "\(client.pairedMacs.count)"),
            ("Connection", connection),
            ("Macs seen on the network", "\(discoveredMacs.count)"),
            ("Addresses for away", "\(macToldAddresses.count) from the Mac\(typedAddress != nil ? ", 1 typed" : "")"),
            ("Queued dictations", "\(queue.count)"),
            ("Language", settings.language),
            ("Cleanup", "\(settings.cleanupLevel.title)\(settings.cleanupLevel == .custom ? (customInstructionsEdited ? " (edited, \(settings.customInstructions.count) characters)" : " (default)") : "") · \(cleanupAvailability.isAvailable ? "available" : String(describing: cleanupAvailability))"),
            ("Dictionary words", "\(settings.dictionary.count)"),
            ("Auto-stop", settings.autoStop ? "on, \(Int(settings.autoStopDelay)) s" : "off"),
            ("History", settings.historyEnabled ? "on" : "off"),
            ("Microphone permission", { switch Recorder.micStatus { case .granted: return "allowed"; case .denied: return "denied"; default: return "not asked yet" } }()),
            ("Speech permission", { switch Recorder.speechStatus { case .authorized: return "allowed"; case .denied: return "denied"; case .restricted: return "restricted"; default: return "not asked yet" } }()),
        ])
    }

    // MARK: Debug

    #if DEBUG
    var debugSimulating = false
    /// The last dictation's route, for UI tests (`MACROPHONE_ROUTE_PROBE`).
    @Published var routeProbe = ""

    func debugInject(_ text: String, stoppedEarly: Bool = false) {
        recorder.debugShow(text)
        recordingFinished(.init(raw: text, duration: Double(text.count) / 14, reason: stoppedEarly ? .interrupted("debug") : .user,
                                language: settings.language, segments: 1))
    }

    func debugSimulateRecording(_ text: String) {
        debugSimulating = true
        status = .listening
        recorder.simulate(text)
    }

    func debugSeedHistory() {
        struct Seed { var raw: String; var cleaned: String?; var level: CleanupLevel; var target: TargetRef; var send = false
                      var spoken: String? = nil; var detail: String?; var ago: Double; var late = false }
        let claude = TargetRef.app(bundleID: "com.anthropic.claudefordesktop", windowKey: nil, name: "Claude")
        let seeds: [Seed] = [
            Seed(raw: "Claude, so um the thing I want to try is, uh, make the retry logic in the uploader back off exponentially, starting at one second and capping at thirty, and log every retry with the attempt number",
                 cleaned: "Make the retry logic in the uploader back off exponentially, starting at one second and capping at 30, and log every retry with the attempt number.",
                 level: .medium, target: claude, send: true, spoken: "Claude", detail: "Sent to Claude", ago: 120),
            Seed(raw: "look at the failing snapshot test in the settings screen and tell me why the toggle renders twice, I think it's the, the on appear firing again",
                 cleaned: "Look at the failing snapshot test in the settings screen and tell me why the toggle renders twice. I think it's the onAppear firing again.",
                 level: .medium, target: .app(bundleID: "com.apple.Terminal", windowKey: "41", name: "Terminal — claude"), send: true,
                 detail: "Sent to Terminal — claude", ago: 1_500),
            Seed(raw: "hey Sam the build is green again I'll cut the release after lunch",
                 cleaned: "Hey Sam, the build is green again. I'll cut the release after lunch.",
                 level: .light, target: .frontApp, detail: "Pasted into Slack", ago: 4_000),
            Seed(raw: "compare SQLite and Postgres for an offline first iOS app with sync, keep it to a table",
                 cleaned: "Compare SQLite and Postgres for an offline-first iOS app with sync. Keep it to a table.",
                 level: .medium, target: claude, send: true, detail: "Sent to Claude", ago: 9_000, late: true),
            Seed(raw: "rename fetch user to load user everywhere and update the tests",
                 cleaned: "Rename fetchUser to loadUser everywhere and update the tests.",
                 level: .medium, target: .clipboard, detail: "Copied to clipboard", ago: 90_000),
        ]
        for s in seeds.reversed() {
            let d = Dictation(createdAt: Date().addingTimeInterval(-s.ago), raw: s.raw, cleaned: s.cleaned, cleanupLevel: s.level,
                              language: "en-US", target: s.target, send: s.send, targetSpoken: s.spoken != nil ? true : nil,
                              duration: Double(s.raw.count) / 14, sourceDevice: settings.deviceName)
            history.add(HistoryItem(dictation: d, delivery: .delivered, detail: s.detail, macName: "Sameer's MacBook Pro",
                                    wasDelayed: s.late, deliveredAt: Date(), spokenPrefix: s.spoken))
        }
        refreshHistory()
    }

    /// Stands in for the Mac's open apps.
    func debugFakeTargets(_ list: [LiveTarget]) {
        debugTargetsLocked = true
        liveTargets = list
        targetsCurrent = true
        saveTargets(list)
    }

    func debugSetStatus(_ s: DeliveryStatus) { status = s; bumpPulse() }

    func debugFailPairing() { pairingFailed(LinkError.macNotFound) }

    var debugTargetsLocked = false

    var debugPairingLocked = false

    /// Claude and Terminal answered (MACROPHONE_FAKE_NEEDS=1, after the fake targets).
    func debugFakeNeeds() {
        needsYou = liveTargets.filter { ["Claude", "Terminal"].contains($0.appName) }.map {
            NeedsYou(bundleID: $0.bundleID, windowKey: $0.windowKey ?? "1", since: Date(), asking: $0.appName == "Terminal")
        }
        publishWidget()
    }

    /// "Studio Mac" or "Studio Mac|MacBook Air": the first is active and connected, the rest paired.
    func debugFakePairing(mac: String) {
        debugPairingLocked = true
        // "none": no Mac paired; "<name>@offline": paired, and the Mac not found.
        if mac == "none" { pairedMacs = []; pairedMac = nil; linkState = .notPaired; return }
        let offline = mac.hasSuffix("@offline")
        let names = mac.replacingOccurrences(of: "@offline", with: "").split(separator: "|").map(String.init)
        pairedMacs = names.enumerated().map { PairedPeer(id: UUID(), name: $1, pairedAt: Date().addingTimeInterval(Double($0) * 60 - 3_600)) }
        pairedMac = pairedMacs.first
        linkState = offline ? .unreachable(names.first ?? mac) : .connected(names.first ?? mac)
    }

    /// The fake roll: the pill's name moves to the next fake Mac (no link to switch).
    func debugFakeStep(_ step: Int) {
        guard let next = MacRoster.step(step, from: pairedMac?.id, in: pairedMacs) else { return }
        macRollUp = step > 0
        pairedMac = next
        linkState = .connected(next.name)
        Haptics.pick()
    }
    #endif
}

extension AppModel: LinkClientDelegate {
    func linkClient(_ client: LinkClient, stateChanged state: LinkClient.State) {
        guard client === self.client else { return }
        #if DEBUG
        if debugPairingLocked { return }
        #endif
        let was = linkState
        linkState = state
        refreshMacs()
        isRemote = client.isRemote
        linkRoute = client.route
        if case .connected = state { flushQueue() } else { targetsCurrent = false }
        // Another Mac, or none: its agents aren't this one's.
        if case .notPaired = state { needsYou = [] }
        // The link to the Mac it was connected to dropped while he's here: one word until it's back.
        switch state {
        case .connected, .notPaired: endReconnecting(); endReturning()
        default:
            if case .connected = was, sceneActive, pairedMac?.id == connectedMacID { beginReconnecting() }
        }
        switch state {
        case .connected:
            connectedMacID = pairedMac?.id
            lastRoute = client.route
            if !connectedLastSession { connectedLastSession = true; UserDefaults.standard.set(true, forKey: "link.wasConnected") }
        case .notPaired, .unreachable:
            if case .notPaired = state { waitingWatch = nil }
            if connectedLastSession { connectedLastSession = false; UserDefaults.standard.set(false, forKey: "link.wasConnected") }
        default: break
        }
        switch state {
        case .connected: watcher.linkChanged(connected: true)
        case .notPaired: watcher.linkChanged(connected: false, gone: true)
        default: watcher.linkChanged(connected: false)
        }
        // A quick action or Shortcut asked for the whole screen before the Mac was here.
        if case .connected = state, waitingWholeScreen { waitingWholeScreen = false; watchWholeScreenWhenReady() }
        // Watch, tapped while the link was on its way back.
        if case .connected = state, let t = waitingWatch { waitingWatch = nil; watcher.open(t) }
        // What's in front on the Mac (Model/FrontWindowHere.swift): its word goes with the link;
        // Watch What's in Front, asked for before the Mac was here, goes on the connect.
        if case .connected = state { frontLinkChanged(connected: true) } else { frontLinkChanged(connected: false) }
        // On the Duo's inner screen with nothing watched yet: the pick's window, now that the Mac is here.
        if case .connected = state { openWindowForPose() }
    }

    // MARK: The iPhone Duo (Oct 25 2026)

    /// How the Duo is held changed. Opening it (flat, the laptop, the book) brings the picked
    /// app's window up by itself — the Whole Screen when the pick is the Clipboard or Where I'm
    /// typing — so the inner screen is the Mac; closing it puts the main screen back if the pose
    /// opened the window. Between inner poses nothing is opened or closed: the deck just re-lays.
    private func poseChanged(_ pose: FoldPose) {
        let was = lastPose
        lastPose = pose
        // The inner screen: Done keeps the picture (the glance); folded, the picture fills its
        // half and a window the Mac can reshape takes the half's shape.
        watcher.glanceOnDone = pose.isInner
        watcher.setFillsView(pose.isFolded)
        if !Watcher.allowsFullScreen(pose) { watcher.setFullScreen(false) }
        watcher.input.poseChanged(pose)
        // A fitted window may follow the new layout's shape (only a pose change arms this).
        watcher.poseSettled()
        if pose.isInner != was.isInner {
            // The scene is on the other screen: UIKit asks the delegate again which ways the
            // screen may turn (every way inside, upright on the cover).
            for scene in UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }) {
                for window in scene.windows { window.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations() }
            }
        }
        // (Folding with nothing open opens it too: at launch the first pose is the flat screen's,
        // guessed from the screen's size before the scene's and the hinge's, then the laptop.)
        if pose.isInner, !was.isInner || pose.isFolded && !was.isFolded && !watcher.isOpen {
            openWindowForPose()
        } else if pose.isFolded, !was.isFolded, watcher.glancing, let t = watcher.target {
            // Folding the open screen into a laptop or a book is picking the Mac up: the window
            // it was glancing at comes in hand, with the deck (Nov 1 2026).
            watcher.open(t)
            log.add("pose: \(pose.name) — the glanced window comes in hand")
        } else if !pose.isInner, was.isInner {
            if openedByPose, watcher.isOpen { watcher.close(); log.add("pose: closed — the window view the pose opened closes with it") }
            // A glance has no place on the cover (Done there closes): it closes with the screen.
            else if watcher.glancing { watcher.close() }
            openedByPose = false
        }
    }

    /// The pick's window for the inner screen, when nothing is being watched.
    private func openWindowForPose() {
        // Folded it's the window in hand from the first frame (Nov 7 2026): opened or launched as
        // a laptop or a book it drew the desktop first and cross-faded into the deck once the link
        // came. Without the link the watch holds the window's kept picture and asks again when
        // it's up; flat, the glance waits for the link as before.
        let early = lastPose.isFolded && pairedMac != nil
        guard lastPose.isInner, !watcher.isOpen, isConnected || early, !recorder.isActive else { return }
        watcher.glanceOnDone = true
        let pick = settings.selection.target
        switch pick {
        case .app:
            // An app that isn't open on the Mac has no window to show (the glance says so). Not
            // connected yet, the last list the Mac sent says (nothing known: open it anyway).
            guard !isNotOpen(pick) else { return }
            watcher.open(pick)
        case .clipboard, .frontApp:
            // The Mac's whole screen: what it offered when last connected, until it says again.
            guard isConnected ? watcher.canWatchDesktop : UserDefaults.standard.bool(forKey: "bar.had.wholeScreen") else { return }
            watcher.open(reach.wholeScreenTarget)
        }
        guard watcher.isOpen else { return }
        openedByPose = true
        // Opened flat (on its side, the phone's natural way open; or upright): the cover's view
        // goes on in its half and the window is the more there is to see in the other — live,
        // not yet in hand (Nov 1 2026). Folded, it's a laptop or a book: in hand at once.
        if !lastPose.isFolded { watcher.glance() }
        log.add("pose: \(lastPose.name) — opened the window view\(watcher.glancing ? " (the glance)" : "")")
    }

    /// A pick while the inner screen glances: the window beside Send to follows it.
    private func glanceFollowsPick() {
        guard watcher.glancing, lastPose.isInner, isConnected, !recorder.isActive else { return }
        let pick = settings.selection.target
        switch pick {
        case .app:
            guard !isNotOpen(pick), watcher.target != pick else { return }
            watcher.open(pick)
        case .clipboard, .frontApp:
            guard watcher.canWatchDesktop, !watcher.isDesktop else { return }
            watcher.open(reach.wholeScreenTarget)
        }
        watcher.glance()
    }

    /// The window view, from the inner screen's glance (after Done): the same window the pose opens.
    func showWindowForPose() {
        #if DEBUG
        HitchProbe.shared.begin("show")
        #endif
        openedByPose = false
        let pick = settings.selection.target
        if case .app = pick { if !isNotOpen(pick) { watcher.open(pick) } } else if watcher.canWatchDesktop { watcher.open(reach.wholeScreenTarget) }
    }

    func linkClient(_ client: LinkClient, discovered macs: [DiscoveredMac]) {
        guard client === self.client else { return }
        discoveredMacs = macs
    }

    /// An older Mac still sends its automations; the phone no longer offers them.

    func linkClient(_ client: LinkClient, targets: [LiveTarget], macID: UUID) {
        guard client === self.client else { return }
        #if DEBUG
        if debugTargetsLocked { return }
        #endif
        guard macID == pairedMac?.id else { return }   // a list from the Mac before the switch
        liveTargets = targets
        targetsCurrent = true
        saveTargets(targets)
        log.add("open apps on the Mac: \(targets.count)")
        MacrophoneShortcuts.updateAppShortcutParameters()
    }

    /// Changed on the Mac: apply it here, and don't send it back.
    func linkClient(_ client: LinkClient, selectionChanged selection: SendSelection, macID: UUID) {
        guard client === self.client, macID == pairedMac?.id else { return }
        recordingOverride = nil
        var selection = selection
        // Show the app the way the phone lists it ("Terminal — claude"), whatever name the Mac sent.
        if case .app = selection.target, let live = liveTarget(for: selection.target) {
            selection = SendSelection(target: live.ref, send: selection.send)
        }
        settings.selection = selection
        log.add("send to changed on the Mac: \(Self.kind(selection.target))\(selection.send ? " + send" : "")")
    }

    /// Where a dictation finally landed on the Mac. A retry from the Mac's popup reports again:
    /// the latest result wins.
    func linkClient(_ client: LinkClient, landed id: UUID, result: LandingResult, detail: String) {
        guard client === self.client else { return }
        #if DEBUG
        // Tests: a Mac that never confirms (ignore), or an older one that never could (ignore-old).
        if ["ignore", "ignore-old"].contains(DebugHooks.env["MACROPHONE_LANDINGS"] ?? "") { return }
        #endif
        if let mac = client.activeMac { UserDefaults.standard.set(true, forKey: "landing.reports.\(mac.id.uuidString)") }
        updateItem(id) { $0.landing = result; $0.landingDetail = detail; $0.landingUnconfirmed = nil }
        log.add("landed: \(result.rawValue)")
        let waiting = awaitingLanding?.id == id
        // The one on screen (or the newest, after a retry on the Mac) shows it; older ones go to History.
        guard waiting || latest?.id == id else { return }
        switch status {
        case .landing, .landed, .unconfirmed, .delivered, .ready: break
        default: if !waiting { return }
        }
        showLanding(id, late: awaitingLanding?.late ?? (item(id)?.wasDelayed ?? false))
    }

    func linkClient(_ client: LinkClient, installedApps: [MacApp]) {
        guard client === self.client else { return }
        macApps = installedApps
        macAppsLoaded = true
    }

    func linkClient(_ client: LinkClient, appQuit bundleID: String, ok: Bool, detail: String) {
        guard client === self.client else { return }
        quitting.remove(bundleID)
        if ok { Haptics.landed() } else { Haptics.caution() }
        explain(detail)
        // The lists follow: its row says it's closed, and it leaves Send to.
        _ = client.listApps()
        client.refreshTargets()
    }

    func linkClient(_ client: LinkClient, appOpened bundleID: String, ok: Bool, detail: String) {
        guard client === self.client else { return }
        if ok {
            Haptics.landed()
            explain("\(detail) — it's where you send now")
            // Its window shows up a moment after launch.
            Task { [weak self] in
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                self?.client.refreshTargets()
            }
        } else {
            justOpened[bundleID] = nil
            Haptics.failed()
            explain(detail)
        }
    }

    func linkClient(_ client: LinkClient, watchState: WatchState) {
        guard client === self.client else { return }
        watcher.received(watchState)
    }

    func linkClient(_ client: LinkClient, watchFrame: WatchFrame) {
        guard client === self.client else { return }
        watcher.received(watchFrame)
    }

    func linkClient(_ client: LinkClient, watchVideo: WatchVideoFrame) {
        guard client === self.client else { return }
        watcher.received(watchVideo)
    }

    func linkClient(_ client: LinkClient, attention: Attention) {
        guard client === self.client, settings.agentAlerts else { return }
        // Already looking at that window: its answers are on screen.
        if sceneActive, watcher.isOpen, watcher.target == attention.ref, !watcher.phase.isPaused { return }
        AgentAlerts.shared.post(attention)
        log.add("attention: \(attention.appName) is asking")
    }

    /// The Mac's whole screen, live — Send to stays as it is (dictations still go to the picked app).
    func watchWholeScreen() {
        guard isConnected, watcher.canWatchDesktop else { return }
        // The whole screen's words go where you tap into a text box (Oct 18 2026).
        if settings.selection.target != .frontApp { pick(.frontApp) }
        watcher.open(reach.wholeScreenTarget)
    }

    /// From the whole screen to the app in front's own window (and Send to with it).
    func watchApp(_ front: FrontApp) {
        Haptics.pick()
        if let t = liveTargets.first(where: { $0.bundleID == front.bundleID }) {
            pick(t.ref)
            watcher.open(t.ref)
        } else {
            watcher.open(.app(bundleID: front.bundleID, windowKey: nil, name: front.name))
        }
    }

    // MARK: The clipboard, photos and files (Oct 18 2026)

    var canShareClipboard: Bool { client.canShareClipboard }
    var canAttach: Bool { client.canAttach }
    /// The Mac saves a photo or file to its Downloads (and shows it in Finder) when asked.
    var canSaveToDownloads: Bool { client.canSaveToDownloads }

    /// The Mac's clipboard onto this iPhone's.
    func copyMacClipboard() {
        guard client.requestClipboard() else { explain("Update Macrophone on your Mac to share its clipboard"); return }
        Haptics.press()
        explain("Asking your Mac for its clipboard…")
    }

    /// This iPhone's clipboard onto the Mac's (iOS asks first, the first time).
    func sendClipboardToMac() {
        let pb = UIPasteboard.general
        var item = ClipboardItem()
        if pb.hasStrings, let s = pb.string { item.text = s }
        else if pb.hasImages, let img = pb.image { item.image = Self.jpeg(img, maxBytes: ClipboardItem.maxImage) }
        guard !item.isEmpty else { explain("Your \(Device.name)'s clipboard is empty"); return }
        guard client.sendClipboard(item) else {
            explain(item.text.map { $0.utf8.count > ClipboardItem.maxText } == true ? "That's too long to send" : "Update Macrophone on your Mac to share the clipboard")
            return
        }
        Haptics.press()
        log.add("clipboard: sent the phone's")
    }

    func linkClient(_ client: LinkClient, clipboard: ClipboardItem?, detail: String) {
        guard client === self.client else { return }
        if let clipboard {
            if let t = clipboard.text { UIPasteboard.general.string = t }
            else if let d = clipboard.image, let img = UIImage(data: d) { UIPasteboard.general.image = img }
            Haptics.landed()
            log.add("clipboard: the Mac's is on the phone")
        }
        explain(detail)
    }

    /// A photo into the chat you send to (or the window you watch): at most 2,400 pixels across.
    func sendPhoto(_ image: UIImage) {
        guard let data = Self.jpeg(image, maxBytes: 8_000_000, side: 2400) else { explain("Couldn't read that photo"); return }
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
        sendAttachment(data, filename: "Photo \(f.string(from: Date())).jpg", kind: "image")
    }

    func sendFile(_ url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url) else { explain("Couldn't read that file"); return }
        let image = ["png", "jpg", "jpeg", "heic", "gif", "webp", "tiff"].contains(url.pathExtension.lowercased())
        sendAttachment(data, filename: url.lastPathComponent, kind: image ? "image" : "file")
    }

    /// Where a photo or file goes: the window you watch, else the Send to pick.
    var attachTarget: TargetRef { watcher.isOpen ? (watcher.target ?? selection.target) : selection.target }

    private func sendAttachment(_ data: Data, filename: String, kind: String) {
        // Save to Mac's Downloads (Oct 19 2026, UI/SendToMac.swift): asked for in the menu, or
        // where the place has no chat to paste into (the clipboard, Finder, the whole screen).
        let target = attachTarget
        let asked = attachToDownloads
        attachToDownloads = false
        let downloads = canSaveToDownloads && (asked || SaveToDownloads.isDefault(for: target))
        guard data.count <= AttachmentChunk.chunkSize * AttachmentChunk.maxChunks else { explain("That's over 20 MB — too big to send"); return }
        guard let id = client.sendAttachment(data, filename: filename, kind: kind, target: target, downloads: downloads) else {
            explain(isConnected ? "Update Macrophone on your Mac to send photos and files" : "Your Mac isn't connected")
            return
        }
        Haptics.press()
        let what = kind == "image" ? "the photo" : "the file"
        let name = Places.appName(target, in: self)
        sendingAttachment = downloads ? "Saving \(what) to your Mac's Downloads…" : "Sending \(what) to \(name)…"
        explain(sendingAttachment ?? "", for: 30)
        log.add("attachment: sending (\(kind))\(downloads ? " to Downloads" : "")")
        // Confirmed like a paste when it lands (Nov 7 2026, round 4): the pill under the mic, with
        // the photo itself in it — bigger than a dictation, and as easy to send into the wrong chat.
        attachmentsInFlight[id] = LandedChip(id: id, words: downloads ? "Saved to your Mac's Downloads" : "Added to \(name)", ok: true,
                                             kind: downloads ? .downloads : kind == "image" ? .photo : .file)
        if kind == "image", !downloads, let image = UIImage(data: data) {
            Task { [weak self] in
                let thumb = await image.byPreparingThumbnail(ofSize: CGSize(width: 96, height: 96))
                self?.attachmentsInFlight[id]?.thumbnail = thumb
            }
        }
    }

    func linkClient(_ client: LinkClient, attachmentLanded id: UUID, ok: Bool, detail: String) {
        guard client === self.client else { return }
        sendingAttachment = nil
        if ok { Haptics.landed() } else { Haptics.failed() }
        guard var chip = attachmentsInFlight.removeValue(forKey: id) else { explain(detail, for: 4); return }
        chip.landedAt = Date()
        if !ok {
            chip.ok = false
            chip.thumbnail = nil
            chip.words = "Couldn't send \(chip.kind == .photo ? "the photo" : "the file")"
        }
        showChip(chip)
        // The line under it once the pill has had its moment: the Mac's own words when something
        // went wrong or it went to Downloads; into a chat, the mic is the next step.
        let line = !ok || chip.kind == .downloads ? detail : "Say what it's for"
        if !line.isEmpty { explain(line, for: Self.pillHold + 4) }
    }

    /// JPEG at most `maxBytes`, the long side at most `side` pixels.
    static func jpeg(_ image: UIImage, maxBytes: Int, side: CGFloat = 2400) -> Data? {
        let long = max(image.size.width, image.size.height) * image.scale
        let k = min(1, side / max(long, 1))
        let size = CGSize(width: image.size.width * image.scale * k, height: image.size.height * image.scale * k)
        let fmt = UIGraphicsImageRendererFormat(); fmt.scale = 1
        let scaled = UIGraphicsImageRenderer(size: size, format: fmt).image { _ in image.draw(in: CGRect(origin: .zero, size: size)) }
        for q in [0.85, 0.7, 0.5] as [CGFloat] {
            if let d = scaled.jpegData(compressionQuality: q), d.count <= maxBytes { return d }
        }
        return nil
    }

    func linkClient(_ client: LinkClient, windows: [LiveTarget]) {
        guard client === self.client else { return }
        if everyWindow != windows { everyWindow = windows }
    }

    func linkClient(_ client: LinkClient, needsYou: [NeedsYou]) {
        guard client === self.client else { return }
        if self.needsYou != needsYou { self.needsYou = needsYou; publishWidget() }
    }

    /// The mark for one window or app, if it answered you.
    func needs(_ t: LiveTarget) -> NeedsYou? { needsYou.first { $0.concerns(t) } }

    /// The mark for an app's button: any of its windows that answered you.
    func needs(_ place: PlaceOption) -> NeedsYou? {
        needsYou.first { n in place.windows.contains { n.concerns($0) } }
    }

    /// Looking at it settles it (the Mac agrees within seconds).
    func clearNeeds(for ref: TargetRef) {
        guard case let .app(bid, key, _) = ref else { return }
        needsYou.removeAll { $0.bundleID == bid && (key == nil || $0.windowKey == key) }
        publishWidget()
    }

    /// Alerts through iCloud are set up: say so in the next hello (the Mac then keeps looking
    /// while this app is closed).
    /// Where alerts with the app closed stand, carried in the next hello for the Mac's log
    /// (a word, never anything personal).
    func noteAlertState(_ word: String) {
        client.features.removeAll { $0.hasPrefix("alertState-") }
        client.features.append("alertState-" + word)
    }

    /// The push service this build is signed for, beside the state in the hello.
    func noteAlertPush(_ word: String) {
        client.features.removeAll { $0.hasPrefix("alertPush-") }
        client.features.append("alertPush-" + word)
    }

    func alertsReadyInCloud() {
        guard !client.features.contains(Attention.cloudFeature) else { return }
        client.features.append(Attention.cloudFeature)
    }

    /// "When a chat answers you" changed: the Mac hears it now (or in the next hello).
    func setChatAnswers(_ on: Bool) {
        client.setChatAnswers(on)
        log.add("chat answers: \(on ? "on" : "off")")
        Task {
            if on { await AgentAlerts.shared.askIfNeeded(force: true) }
            else if !AgentAlerts.shared.wanted { await AgentAlerts.shared.unsubscribeInCloud() }
        }
    }

    /// A tapped alert: watch that window (and send there), where its answers wait — at the
    /// bottom, where an answer is (Nov 8 2026: the zoom you left it at stays).
    // MARK: Answering from the notification (Nov 9 2026)

    /// The link, for something asked while the app isn't on screen (a notification's button may
    /// have launched it in the background): up to nine seconds to connect.
    private func connectForBackgroundWork() async -> Bool {
        guard isPaired else { return false }
        client.start()
        for _ in 0..<60 where !client.isConnected { try? await Task.sleep(nanoseconds: 150_000_000) }
        return client.isConnected
    }

    /// …and let go of again once it's done, if the app never came to the front.
    private func backgroundWorkDone() async {
        try? await Task.sleep(nanoseconds: 1_500_000_000)
        if !sceneActive, !recorder.isActive, inFlight == 0 { client.stop() }
    }

    /// An answer's button: the Mac gives it to the window if it still asks that question. A miss
    /// says so in a notification of its own (a tap on it opens the window).
    func answerFromNotification(ref: TargetRef, promptID: String, index: Int) async {
        var result: AlertAnswerResult?
        if await connectForBackgroundWork() {
            result = await client.answerAlert(AlertAnswer(ref: ref, promptID: promptID, index: index))
        }
        log.add("notification answer: \(result?.ok == true ? "given" : (result == nil ? "no word from the Mac" : "not given"))")
        if result?.ok != true {
            let why = result?.detail ?? (client.isConnected && !client.macCanAnswerAlerts
                ? "Update Macrophone on \(macName) to answer from a notification."
                : "\(macName) couldn't be reached. Open Macrophone to answer.")
            AgentAlerts.shared.say("Not answered", body: why, ref: ref)
        }
        await backgroundWorkDone()
    }

    /// Reply: the words go into that window and are sent, as a dictation would be.
    func replyFromNotification(ref: TargetRef, text: String) async {
        let body = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !body.isEmpty else { return }
        _ = await connectForBackgroundWork()
        let d = Dictation(raw: body, language: settings.language, target: ref, send: ref.canSend, sourceDevice: settings.deviceName)
        history.add(HistoryItem(dictation: d, delivery: .sending))
        refreshHistory()
        log.add("notification reply: \(Self.kind(ref))")
        await deliver(d, resend: false)
        switch item(d.id)?.delivery {
        case .queued?: AgentAlerts.shared.say("Reply waiting", body: "\(macName) isn't reachable. It'll go when it is.", ref: ref)
        case .failed?: AgentAlerts.shared.say("Reply not delivered", body: "\(macName) couldn't put it in that window. It's in History.", ref: ref)
        default: break
        }
        await backgroundWorkDone()
    }

    func openAttention(_ ref: TargetRef) {
        if case .app = ref, ref != settings.selection.target { pick(ref) }
        let already = watcher.isShowing && watcher.target == ref
        Watcher.lookAtNewest(ref)
        watcher.open(ref)
        if already { watcher.showNewest() }
    }

    func linkClient(_ client: LinkClient, localNetworkDenied: Bool) {
        guard client === self.client else { return }
        self.localNetworkDenied = localNetworkDenied
    }

    func linkClient(_ client: LinkClient, remoteAddresses: [RemoteAddress], macID: UUID) {
        guard client === self.client else { return }
        self.remoteAddresses = client.remoteAddresses
        refreshMacs()
    }

    func linkClient(_ client: LinkClient, pathChanged remote: Bool) {
        guard client === self.client else { return }
        isRemote = remote
        linkRoute = client.route
        log.add("link now \(client.route?.rawValue ?? "unknown")")
    }

    func linkClient(_ client: LinkClient, unpairedBy macID: UUID) {
        guard client === self.client else { return }
        log.add("the Mac forgot this iPhone")
        let name = pairedMacs.first { $0.id == macID }?.name ?? "Your Mac"
        WakeOnLAN.forget(macID)
        // Only the active Mac has a session (or a dial) to forget us on.
        if watcher.isOpen { watcher.close() }
        forgetMac(macID, wasActive: true)
        status = .notice(pairedMac == nil ? "\(name) forgot this \(Device.name). Pair again to send to it."
                         : "\(name) forgot this \(Device.name). Sending to \(macName) now.")
    }
}

/// The intents' way in (they're compiled into the extension too, where this doesn't exist).
enum IntentBridge {
    @MainActor static func startRecording(targetID: String?, name: String?) async {
        await AppModel.shared.startFromIntent(targetID: targetID, name: name)
    }

    @MainActor static func dictate() async -> String? {
        await AppModel.shared.dictateForIntent()
    }

    @MainActor static func sendText(_ text: String, targetID: String?, name: String?, send: Bool?) async -> String {
        await AppModel.shared.sendTextFromIntent(text, targetID: targetID, name: name, send: send)
    }

    @MainActor static func watch(targetID: String?, name: String?) async {
        AppModel.shared.watchFromIntent(targetID: targetID, name: name)
    }

    /// Watch What's in Front (the intent, the control): the Mac's front window, once it's here.
    @MainActor static func watchFront() async {
        AppModel.shared.watchWhatsInFront()
    }
}

/// Resumes a continuation exactly once, whoever gets there first.
final class ResumeOnce<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<T, Never>?
    init(_ c: CheckedContinuation<T, Never>) { continuation = c }
    func resume(_ value: T) {
        lock.lock()
        let c = continuation
        continuation = nil
        lock.unlock()
        c?.resume(returning: value)
    }
}

extension AppModel: LinkClientUndoDelegate {
    func linkClient(_ client: LinkClient, undoDone r: UndoResult) {
        log.add("undo: \(r.ok ? "done" : "not done")")
        if r.ok { Haptics.landed() } else { Haptics.caution() }
        // History's row reads "Undone from the phone", as the Mac's own History does; the line
        // under the mic says what was taken out, by name, in the app's own even tone once the pill
        // has said "Undone" (a caution-coloured notice read as something wrong — Nov 7 2026).
        if r.ok { updateItem(r.id) { $0.landingDetail = Self.undoneWords } }
        if r.ok { Delight.shared.undone(id: r.id) }
        if r.ok {
            let app = item(r.id)?.dictation.target.map { Places.appName($0, in: self) } ?? "your Mac"
            // The landing's own reset to ready would drop the note (a status change clears it).
            statusReset?.cancel()
            if case .landed = status { status = .ready }
            explain("Took the paste out of \(app)", for: 2 + 5)
        }
        if undoable?.id == r.id { rememberUndoable(nil) }
        guard landedChip?.id == r.id else { return }
        showChip(LandedChip(id: r.id, words: r.ok ? "Undone" : r.detail, ok: r.ok, undone: r.ok), for: 2)
    }

    /// The History row's words for a paste the phone took back.
    static let undoneWords = "Undone from the phone"
}

extension HistoryItem {
    /// Taken back from the phone (`AppModel.undoneWords`).
    var wasUndone: Bool { landingDetail == AppModel.undoneWords }
}
