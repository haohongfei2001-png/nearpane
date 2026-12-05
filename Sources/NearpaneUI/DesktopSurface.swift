import SwiftUI
import NearpaneCore

private typealias ViewState<T> = State<T>

@Observable @MainActor final class SurfaceDisplay {
    var id: String?
    var primaryID: String?
    var referenceHeight: Double?
    var referenceWidth: Double?
    var presentationEdge: SurfaceEdge?
    var revealModuleID: String?
    var isFullscreenPresentation = false
    var content: PanelContent = .full
    var secondary = false
    var sizeForm: PanelSizeForm = .full
    var usesDefaultExpandedRim = false
    var interactionVisible = false
    var spaceCount = 0
    var spaceCountResolved = false
    var displayAspectRatio = 16.0 / 9.0
    // The intrinsic note request can grow while the current viewport compresses
    // its allocated frame to the same size. Keep that request observable as well.
    @ObservationIgnored var updateMaterial: ((SurfaceLayout, Double) -> Void)?
    @ObservationIgnored weak var pointer: WorkspacePointerRegistry?
}

struct DesktopSurface: View {
    let host: HostSession
    let displayID: String?
    let enabled: Bool
    var display: SurfaceDisplay?
    var settings: DisplaySettings = .init()
    var openPermissions: (() -> Void)? = nil
    var horizontal = false
    var cardSize = SurfaceRect(width: 240, height: 142)
    @ViewState private var appBadges: [DesktopWindowKey: WindowAppBadges.Badge] = [:]
    @ViewState private var appleStages = AppleNativeStages()
    @ViewState private var appleDrag = AppleNativeStageDrag()
    @ViewState private var selectionFeedback = StageSidebarSelectionFeedback()
    private let navigation = NativeSidebarNavigation.shared
    // Rendering reads the state already observed by the display and permission
    // monitors. Actual actions and gallery pixel admission recheck native access.
    private var panelPresented: Bool {
        navigation.dispatchAvailable && enabled && host.isRunning && !host.configuration.surfaceHidden &&
            display?.interactionVisible == true && display?.id == displayID
    }
    private var currentCardsPresented: Bool {
        panelPresented && display?.pointer?.windowPreviews?.currentDesktop?.departingPictures == nil
    }
    // An installed Spaces card cannot fall back to the ordinary one-window
    // selector while its signed environment qualification is unavailable.
    private var stageNavigationAvailable: Bool {
        guard PublicReleasePreset.isR4 else { return true }
        guard let stage = display?.pointer?.windowPreviews?.currentDesktop?.stageEngine else { return false }
        return stage.officialModuleActive && stage.observedCapability == .spaces && stage.routesGroupChoice
    }
    private var navigationPresented: Bool { currentCardsPresented && !displayingAppleStages && stageNavigationAvailable }
    private var panelAvailable: Bool { panelPresented && WindowContentPreview.sessionAvailable() }
    private var currentCardsAcceptInput: Bool {
        currentCardsPresented && WindowContentPreview.sessionAvailable()
    }
    private var canNavigate: Bool { navigationPresented && WindowContentPreview.sessionAvailable() }

    // A visible card is required to accept a choice. Its later folding or a
    // retained drawing cannot revoke that choice's original window authority.
    func stageSelectionEnvironmentRejection(in originalFeed: CurrentDesktopWindows,
        dispatchAvailable: Bool, sessionAvailable: @autoclosure () -> Bool,
        stageAvailable: @autoclosure () -> Bool) -> String? {
        guard enabled, host.isRunning else { return "hostUnavailable" }
        guard !host.configuration.surfaceHidden else { return "surfaceHidden" }
        guard host.registry.preferences.contains(where: { $0.id == BuiltinCatalog.desktop && $0.enabled })
        else { return "spacesDisabled" }
        guard dispatchAvailable else { return "dispatchUnavailable" }
        guard let displayID, display?.id == displayID else { return "displayChanged" }
        guard display?.pointer?.windowPreviews?.currentDesktop === originalFeed else { return "feedChanged" }
        guard stageAvailable(), !displayingAppleStages else { return "stageUnavailable" }
        guard sessionAvailable() else { return "sessionUnavailable" }
        return nil
    }

    private func stageSelectionRejection(in feed: CurrentDesktopWindows) -> String? {
        stageSelectionEnvironmentRejection(in: feed, dispatchAvailable: navigation.dispatchAvailable,
            sessionAvailable: WindowContentPreview.sessionAvailable(), stageAvailable: stageNavigationAvailable)
    }
    @ViewState private var selectionIssue: String?
    private struct NameEdit {
        let group: StageGroupDirectory.Group
        let member: NativeSidebarMember
        let lifetimes: [UUID]
    }
    @ViewState private var nameEdit: NameEdit?
    @ViewState private var groupName = ""

    private var rawOverview: DesktopSnapshot? {
        if let feed = display?.pointer?.windowPreviews?.currentDesktop {
            return feed.snapshot
        }
        return host.providerFailed ? nil : host.bus.desktop
    }

    private var overview: DesktopSnapshot? {
        rawOverview.map(project)
    }

    private var displayingAppleStages: Bool {
        let departing = display?.pointer?.windowPreviews?.currentDesktop?.departingPictures
        return (departing?.snapshot ?? rawOverview)?.native?.stageManagerEnabled == true
    }

    private func project(_ value: DesktopSnapshot) -> DesktopSnapshot {
        var snapshot = value
        if snapshot.native?.population == .workWindows && snapshot.native?.catalogComplete == nil {
            // The general desktop reader has no catalogue role field. Its exact AX
            // standard-window witness is the only usable fallback for actual users.
            snapshot.windows.removeAll { !$0.canWitnessCurrentSpace }
        }
        return display?.pointer?.windowPreviews?.currentDesktop?.stageEngine.snapshotForGroups(snapshot) ?? snapshot
    }

    private var previewSize: CGSize { CGSize(width: cardSize.width, height: cardSize.height) }

    private struct PreviewMetrics: Equatable {
        var count = 0
        var aspect = 16.0 / 9.0
        var resolved = false
    }

    static func presentedWindows(_ windows: [WindowObservation], groups: [StageGroupDirectory.Group],
                                 permits: (NativeSpaceWindow) -> Bool) -> [WindowObservation] {
        // A mixed group remains intact until its original windows have returned.
        // Do not expose its remaining members as cards which cannot yet activate.
        let waiting = Set(groups.filter { !$0.members.allSatisfy({ permits($0.windowHint) }) }
            .flatMap { $0.members.map(\.windowHint) })
        return windows.filter { window in
            guard let key = DesktopWindowKey(window) else { return true }
            let identity = NativeSpaceWindow(pid: key.pid, birth: key.birth, number: key.number)
            return permits(identity) && !waiting.contains(identity)
        }
    }

    private func presentedWindows(_ observed: [WindowObservation], feed: CurrentDesktopWindows?, on display: String) -> [WindowObservation] {
        guard let feed else { return observed }
        let groups = UUID(uuidString: display).map { feed.groups.groups(on: $0) } ?? []
        let windows = Self.presentedWindows(observed, groups: groups, permits: feed.stageEngine.permitsApplicationRule)
        return feed.ordered(windows, on: display)
    }

    private func presentedHeldGroups(in feed: CurrentDesktopWindows, on display: String,
                                     nativeSpace: UUID) -> [StageWindowEngineHost.HeldGroup] {
        feed.stageEngine.heldGroups.filter { held in
            guard held.scope.display.uuidString.caseInsensitiveCompare(display) == .orderedSame,
                  held.scope.nativeSpace == nativeSpace,
                  let group = feed.groups.groups(in: held.scope).first(where: { $0.id == held.id }) else { return false }
            return feed.stageEngine.permitsApplicationRules(in: group)
        }
    }

    /// Pure presentation accounting. The outer layout can keep this view mounted
    /// at zero height, so a new observed group can make a previously empty strip reappear.
    private var previewMetrics: PreviewMetrics {
        guard enabled else { return PreviewMetrics(resolved: true) }
        let feed = display?.pointer?.windowPreviews?.currentDesktop
        let departing = feed?.departingPictures
        guard let snapshot = departing.map({ project($0.snapshot) }) ?? overview,
              let screen = snapshot.displays.first(where: { $0.id == displayID }),
              screen.frame.geometry.isValid else { return PreviewMetrics() }
        var result = PreviewMetrics(aspect: screen.frame.width / screen.frame.height)
        guard let native = snapshot.native, !native.windowLimitReached else { return result }
        let now = departing == nil ? Date.now : snapshot.sampledTo
        let uptime = departing == nil ? ProcessInfo.processInfo.systemUptime : native.endedUptime
        guard snapshot.nativeIsFresh(now: now, uptime: uptime) else { return result }
        #if DEBUG
        if let visual = display?.pointer?.windowPreviews?.desktopVisualGroups {
            result.count = visual.groups.count; result.resolved = true
            return result
        }
        #endif
        if snapshot.currentSplitView(on: screen.id, now: now, uptime: uptime) != nil {
            result.count = 1; result.resolved = true; return result
        }
        if native.stageManagerEnabled == true {
            if IndependentStagePolicy.mirrorsAppleStrip && appleStages.matches(snapshot, display: screen.id) {
                result.count = appleStages.groups.count; result.resolved = true
            }
            return result
        }
        let observed = native.population == .markedFixture
            ? snapshot.currentDesktopWindows(on: screen.id, now: now, uptime: uptime)
            : snapshot.activeSpaceWindows(on: screen.id, now: now, uptime: uptime)
        let windows = presentedWindows(observed, feed: feed, on: screen.id)
        let catalog = NativeSpaceCatalog(snapshot, displayID: screen.id, now: now, uptime: uptime)
        let current = catalog.flatMap { map in
            map.rows.first(where: { $0.record.isCurrent }).flatMap { NativeSidebarDestination($0, in: map) }
        }
        let groups = feed?.departingPictures?.groups[screen.id] ?? feed?.visibleGroups(in: snapshot, on: screen) ?? [:]
        var identities = Set<String>()
        for row in DesktopWindowRow.rows(windows) {
            let member = current.flatMap { NativeSidebarMember(row.window, source: $0) }
            if let group = member?.location.flatMap({ groups[$0.window] }) {
                identities.insert("group:" + group.id.uuidString)
            } else { identities.insert("window:\(row.id.pid):\(row.id.number)") }
        }
        if let feed, let current {
            for held in presentedHeldGroups(in: feed, on: screen.id, nativeSpace: current.uuid) {
                identities.insert("group:" + held.id.uuidString)
            }
            if picturesPresented, let gallery = feed.stageGallery, let id = UUID(uuidString: screen.id) {
                let scope = StageGroupScope(display: id, nativeSpace: current.uuid)
                for group in feed.groups.groups(in: scope) where !identities.contains("group:" + group.id.uuidString) &&
                    feed.stageEngine.permitsApplicationRules(in: group) {
                    if let picture = gallery.observedGroups[group.id], picture.matches(snapshot),
                       group.needsReorganization != true, Set(group.members.map(\.id)) == Set(picture.members.map(\.id)),
                       picture.members.contains(where: { gallery.observedImage($0.key, group: group.id, snapshot: snapshot, permitted: true) != nil }) {
                        identities.insert("group:" + group.id.uuidString)
                    }
                }
            }
        }
        result.count = identities.count
        result.resolved = true
        return result
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            roster
                .alert("窗口组名称", isPresented: Binding(get: { nameEdit != nil }, set: {
                    if !$0 { nameEdit = nil }
                }), presenting: nameEdit) { edit in
                    TextField("名称", text: $groupName)
                    Button("保存") { saveName(edit, text: groupName) }
                    Button("取消", role: .cancel) {}
                }
            let feed = display?.pointer?.windowPreviews?.currentDesktop
            if let selectionIssue = navigation.issue ?? selectionIssue ?? feed?.groups.loadIssue ?? feed?.groupIssue {
                Text(selectionIssue).font(.caption2).foregroundStyle(Color(nsColor: SidebarTextColor.secondary)).lineLimit(2)
                    .layoutPriority(1)
            }
            if panelPresented {
                WindowAccessGuide(showPictures: host.configuration.showsWindowThumbnails,
                                  openPermissions: openPermissions)
                    .layoutPriority(1)
            }
        }
        // Scope the region identifier to its own AX group. On macOS a VStack's identifier
        // otherwise propagates to sibling text and buttons, including the permission guide.
        .accessibilityElement(children: .contain)
        .accessibilityLabel("本屏窗口总览")
        .accessibilityHint("选择缩略图可切换窗口组并聚焦所选窗口")
        .accessibilityIdentifier("desktop-reserved-region")
        .refreshWindowPermissions()
        .onChange(of: previewMetrics, initial: true) { _, metrics in
            display?.spaceCount = metrics.count
            display?.spaceCountResolved = metrics.resolved
            display?.displayAspectRatio = metrics.aspect
        }
        .onChange(of: navigation.dispatchAvailable) { _, available in
            if !available { selectionFeedback.clear() }
        }
        .onDisappear { selectionFeedback.clear() }
        .task(id: AppleObservation(display: displayID, visible: panelPresented && displayingAppleStages)) {
            guard IndependentStagePolicy.mirrorsAppleStrip, panelAvailable, let displayID, displayingAppleStages,
                  let feed = display?.pointer?.windowPreviews?.currentDesktop else { return }
            await appleStages.run(display: displayID, snapshot: { rawOverview }, refresh: { await feed.readNow() }, visible: {
                panelPresented && displayingAppleStages
            })
        }
        .task(id: GalleryRun(display: displayID, visible: display?.interactionVisible == true,
                             permitted: picturesPresented, generation: display?.pointer?.windowPreviews?.gallery.generation ?? 0)) {
            WindowOverviewAccess.shared.refresh()
            guard let displayID, picturesPresented, let previews = display?.pointer?.windowPreviews else { return }
            let feed = previews.currentDesktop
            await previews.gallery.run(on: displayID, snapshot: { overview }, allowed: {
                picturesPresented && previews.visibleDisplays.contains(displayID)
            }, recheck: feed.map { feed in { await feed.readForPreview() } }, groups: { sample in
                guard let screen = sample.displays.first(where: { $0.id == displayID }), let area = workArea(for: screen) else { return nil }
                return feed?.pictureGroups(in: sample, screen: screen, area: area)
            })
        }
        .alert("允许窗口组调度？", isPresented: Binding(get: {
            !displayingAppleStages && display?.pointer?.windowPreviews?.currentDesktop?.stageEngine.consentRequest?.scope.display.uuidString.caseInsensitiveCompare(displayID ?? "") == .orderedSame
        }, set: { _ in })) {
            Button("允许") { display?.pointer?.windowPreviews?.currentDesktop?.stageEngine.answerConsent(allow:true) }
            Button("取消",role:.cancel) { display?.pointer?.windowPreviews?.currentDesktop?.stageEngine.answerConsent(allow:false) }
        } message: {
            let n = display?.pointer?.windowPreviews?.currentDesktop?.stageEngine.consentRequest?.lifetimes.count ?? 0
            Text("允许在此屏当前桌面移出、恢复和排列所选组的 \(n) 扇窗口。")
        }
        .onChange(of: navigationPresented) { _, available in
            if !available { nameEdit = nil; navigation.windowSwitch.cancel(on: displayID) }
        }
        .onChange(of: appleStages.ready && currentCardsPresented) { _, available in
            if !available { appleDrag.cancel() }
        }
        .onDisappear {
            appleDrag.cancel()
            navigation.windowSwitch.cancel(on: displayID)
        }
    }

    @ViewBuilder private var roster: some View {
        let departing = display?.pointer?.windowPreviews?.currentDesktop?.departingPictures
        if panelPresented,
           let snapshot = departing.map({ project($0.snapshot) }) ?? overview, let native = snapshot.native,
           let screen = snapshot.displays.first(where: { $0.id == displayID }) {
            TimelineView(.periodic(from: .now, by: 2)) { _ in
                let now = departing == nil ? Date.now : snapshot.sampledTo
                let uptime = departing == nil ? ProcessInfo.processInfo.systemUptime : native.endedUptime
                if snapshot.nativeIsFresh(now: now, uptime: uptime), !native.windowLimitReached {
                    let feed = display?.pointer?.windowPreviews?.currentDesktop
                    let observed = native.population == .markedFixture
                        ? snapshot.currentDesktopWindows(on: screen.id, now: now, uptime: uptime)
                        : snapshot.activeSpaceWindows(on: screen.id, now: now, uptime: uptime)
                    let split = snapshot.currentSplitView(on: screen.id, now: now, uptime: uptime)
                    let windows = presentedWindows(observed, feed: feed, on: screen.id)
                    let catalog = NativeSpaceCatalog(snapshot, displayID: screen.id, now: now, uptime: uptime)
                    GeometryReader { area in
                        let current = catalog.flatMap { map in
                            map.rows.first(where: { $0.record.isCurrent }).flatMap { NativeSidebarDestination($0, in: map) }
                        }
                        let stack = horizontal ? AnyLayout(HStackLayout(alignment: .top, spacing: 8))
                            : AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
                        ScrollView(horizontal ? .horizontal : .vertical) {
                            stack {
                                #if DEBUG
                                if let visual = display?.pointer?.windowPreviews?.desktopVisualGroups {
                                    SidebarDesktopVisualGroupCards(fixture: visual, snapshot: snapshot,
                                        screen: screen, gallery: display?.pointer?.windowPreviews?.gallery,
                                        permitted: picturesPresented, size: previewSize, glass: settings.glass)
                                } else {
                                    productionCards(snapshot: snapshot, native: native, screen: screen,
                                        feed: feed, windows: windows, current: current, split: split,
                                        now: now, uptime: uptime)
                                }
                                #else
                                productionCards(snapshot: snapshot, native: native, screen: screen,
                                    feed: feed, windows: windows, current: current, split: split,
                                    now: now, uptime: uptime)
                                #endif
                            }
                            .overlayScrollbars()
                        }
                        .scrollIndicators(.automatic)
                        .frame(width: area.size.width, height: area.size.height, alignment: .topLeading)
                        .task(id: BadgeRefresh(session: snapshot.sessionID, members: badgeRows(windows, in: snapshot, on: screen).compactMap(DesktopWindowKey.init), visible: currentCardsPresented)) {
                            if currentCardsPresented {
                                let rows = badgeRows(windows, in: snapshot, on: screen)
                                let badges = await WindowAppBadges.resolve(rows)
                                guard !Task.isCancelled else { return }
                                appBadges = Dictionary(uniqueKeysWithValues: DesktopWindowRow.rows(rows).compactMap { row in
                                    guard let badge = badges[row.window.id] else { return nil }
                                    return (row.id, badge)
                                })
                            }
                        }
                    }
                }
            }
            .allowsHitTesting(departing == nil)
            .accessibilityHidden(departing != nil)
        }
    }

    @ViewBuilder private func productionCards(snapshot: DesktopSnapshot, native: DesktopReadEvidence,
        screen: DisplayObservation, feed: CurrentDesktopWindows?, windows: [WindowObservation],
        current: NativeSidebarDestination?, split: NativeSplitViewLayout?, now: Date, uptime: TimeInterval) -> some View {
        if native.stageManagerEnabled == true {
            if IndependentStagePolicy.mirrorsAppleStrip, current?.kind == .ordinary, appleStages.matches(snapshot, display: screen.id) {
                appleWorksets(snapshot, screen: screen, width: previewSize.width)
            } else if let split {
                splitCard(split, snapshot: snapshot, feed: feed, now: now, uptime: uptime)
            } else {
                Text("使用 Nearpane 窗口组前，请关闭系统台前调度。")
                    .font(.caption).foregroundStyle(.secondary)
                    .frame(width: previewSize.width).padding(.vertical, 8)
            }
        } else if let split {
            splitCard(split, snapshot: snapshot, feed: feed, now: now, uptime: uptime)
        } else {
            if !windows.isEmpty { windowList(windows,snapshot:snapshot,screen:screen,width:previewSize.width,source:current,now:now,uptime:uptime) }
            if let feed, let current {
                ForEach(presentedHeldGroups(in: feed, on: screen.id, nativeSpace: current.uuid)) { held in
                    heldCard(held, feed:feed, snapshot:snapshot, screen:screen)
                }
                if picturesPresented, let gallery = feed.stageGallery, let displayID = UUID(uuidString:screen.id) {
                    let scope = StageGroupScope(display:displayID,nativeSpace:current.uuid)
                    let visible = Set(feed.visibleGroups(in:snapshot,on:screen).values.map(\.id))
                    let held = Set(feed.stageEngine.heldGroups.map(\.id))
                    ForEach(feed.groups.groups(in:scope).filter { !visible.contains($0.id) && !held.contains($0.id) &&
                        feed.stageEngine.permitsApplicationRules(in: $0) }) { group in
                        if let picture = gallery.observedGroups[group.id], picture.matches(snapshot),
                           group.needsReorganization != true, Set(group.members.map(\.id)) == Set(picture.members.map(\.id)) {
                            observedCard(group,picture:picture,gallery:gallery,snapshot:snapshot,screen:screen)
                        }
                    }
                }
            }
        }
    }

    private func splitCard(_ split: NativeSplitViewLayout, snapshot: DesktopSnapshot, feed: CurrentDesktopWindows?,
                           now: Date, uptime: TimeInterval) -> some View {
        SpacePreviewCard(size: previewSize, settings: settings.glass) {
            DesktopSplitViewCard(layout: split, snapshot: snapshot, width: max(0, previewSize.width - 16),
                gallery: feed == nil ? nil : display?.pointer?.windowPreviews?.gallery,
                permitted: picturesPresented, badges: appBadges, now: now, uptime: uptime, showsCaption: false)
        }
    }

    private func selectedGroup(_ id: UUID, source: NativeSidebarDestination, feed: CurrentDesktopWindows) -> Bool {
        guard let displayID = UUID(uuidString: source.display) else { return false }
        return feed.groups.activeGroup(in: .init(display: displayID, nativeSpace: source.uuid)) == id
    }

    private func heldCard(_ held: StageWindowEngineHost.HeldGroup, feed: CurrentDesktopWindows,
                          snapshot: DesktopSnapshot, screen: DisplayObservation) -> some View {
        let title = feed.groups.groups(in:held.scope).first { $0.id == held.id }?.name ??
            (held.count == 1 ? "非活动窗口" : "非活动组合 · " + String(held.count))
        let departure = held.departure.flatMap { $0.matches(snapshot) ? $0 : nil }
        var pictures = [UUID:CGImage]()
        if let departure, picturesPresented, let gallery = feed.stageGallery {
            for member in departure.members {
                pictures[member.id] = gallery.heldImage(member,departure:departure,snapshot:snapshot,permitted:true) {
                    feed.stageEngine.confirmsPicture(member, group:held)
                }
            }
        }
        let description = pictures.isEmpty ? "暂无历史画面" : "历史画面 " + String(pictures.count) + "/" + String(held.count)
        func restore(_ member: StageGroupDeparture.Stamp?) {
            guard canNavigate else { return }
            var input = NativeSelectionPermit.inputCounters()
            let epoch = navigation.ownershipEpoch
            let returned = feed.stageEngine.selectionForReturn(held, member: member, in: feed)
            let feedback = selectionFeedback.begin(group: held.id)
            navigation.submit(stage:true, needsInitialObservation: true, holdsObserverAdmissionUntilCompletion: true,
                              outcome: { _ in selectionFeedback.finish(feedback) }) { token in
                if let returned, try await feed.stageEngine.chooseReturnedSelection(returned,
                    selection: member == nil ? .group : .member, in: feed, selectionToken: token, current: {
                        (stageSelectionRejection(in: feed) == nil) && navigation.isCurrent(token) && input == NativeSelectionPermit.inputCounters()
                    }, successor: { stageSelectionRejection(in: feed) == nil ? navigation.queuedGroupChoice(after: token, in: epoch) : nil },
                    initialObservationCompleted: { _ = navigation.completeInitialObservation(for: token, in: epoch) }) { return }
                try await feed.stageEngine.chooseHeld(held, member: member, in:feed, selectionToken: token, current:{
                    (stageSelectionRejection(in: feed) == nil) && navigation.isCurrent(token) && input == NativeSelectionPermit.inputCounters()
                }, inputChanged: {
                    (stageSelectionRejection(in: feed) == nil) && navigation.isCurrent(token) && input != NativeSelectionPermit.inputCounters()
                }, renewInput: {
                    guard stageSelectionRejection(in: feed) == nil, navigation.isCurrent(token) else { return false }
                    input = NativeSelectionPermit.inputCounters(); return true
                }, successor: { stageSelectionRejection(in: feed) == nil ? navigation.queuedGroupChoice(after: token, in: epoch) : nil },
                    initialObservationCompleted: { _ = navigation.completeInitialObservation(for: token, in: epoch) })
            }
        }
        return SpacePreviewCard(size: previewSize, settings: settings.glass,
                                pending: selectionFeedback.isPending(held.id),
                                hoverEnabled: true, selectBackground: { restore(nil) }) {
            ZStack {
                Button { restore(nil) } label: { Color.clear.contentShape(Rectangle()) }
                    .buttonStyle(.plain)
                    .accessibilityLabel(title).accessibilityValue(description)
                    .accessibilityIdentifier("native-held-group:" + held.id.uuidString)
                if let departure {
                    StageGroupHistoryPicture(departure: departure, images: pictures, select: restore, displayFrame: screen.frame)
                } else {
                    Image(systemName: "macwindow").font(.system(size: 18)).foregroundStyle(.secondary)
                        .allowsHitTesting(false).accessibilityHidden(true)
                }
            }
        }
        .help(title + " · " + description)
        .contextMenu {
            if let group = feed.groups.groups(in: held.scope).first(where: { $0.id == held.id }) {
                if let active = feed.groups.activeGroup(in: held.scope), active != held.id {
                    Button("加入当前窗口组") { editHeld(held, change: .joinCurrent, in: feed) }
                        .accessibilityIdentifier("independent-held-join:" + held.id.uuidString)
                }
                if group.members.count > 1 {
                    Menu("将窗口移出组合") {
                        ForEach(Array(group.members.enumerated()), id: \.element.id) { index, member in
                            let name = NSRunningApplication(processIdentifier: member.windowHint.pid)?.localizedName ?? "窗口"
                            Button("\(name) · \(index + 1)") { editHeld(held, change: .detach(member.id), in: feed) }
                                .accessibilityIdentifier("independent-held-detach:" + member.id.uuidString)
                        }
                    }
                }
            }
        }
        .disabled(!navigationPresented)
    }

    private func editHeld(_ held: StageWindowEngineHost.HeldGroup, change: IndependentStageGroupEditing.Change,
                          in feed: CurrentDesktopWindows) {
        guard canNavigate else { return }
        selectionIssue = nil
        IndependentStageGroupEditing.enqueue(change, held: held, in: feed, navigation: navigation) {
            canNavigate
        }
    }

    @ViewBuilder private func observedCard(_ group: StageGroupDirectory.Group, picture: StageGroupDeparture,
                                           gallery: DesktopWindowGallery, snapshot: DesktopSnapshot, screen: DisplayObservation) -> some View {
        let pairs = picture.members.compactMap { member in
            gallery.observedImage(member.key,group:group.id,snapshot:snapshot,permitted:picturesPresented).map { (member.id,$0) }
        }
        if !pairs.isEmpty {
            let title = group.name ?? (group.members.count == 1 ? "窗口" : "窗口组合")
            let status = "历史画面 " + String(pairs.count) + "/" + String(group.members.count)
            SpacePreviewCard(size: previewSize, settings: settings.glass) {
                StageGroupHistoryPicture(departure: picture, images: Dictionary(uniqueKeysWithValues: pairs), displayFrame: screen.frame)
            }
            .accessibilityElement(children: .ignore).accessibilityLabel(title).accessibilityValue(status)
            .accessibilityIdentifier("observed-window-group:" + group.id.uuidString)
            .help(title + " · " + status)
        }
    }

    private var picturesPresented: Bool {
        panelPresented && host.configuration.showsWindowThumbnails && WindowOverviewAccess.shared.grants.contains(.thumbnails)
    }

    private func workArea(for screen: DisplayObservation) -> SurfaceRect? {
        guard let usable = screen.usable else { return nil }
        let bounds = SurfaceRect(width: screen.frame.width, height: screen.frame.height)
        return try? DesktopWorkArea(display: screen.id, screen: bounds, usable: usable,
            primary: display?.secondary != true, settings: settings, fallbackEdge: host.configuration.edge).ordinary
    }

    private func choose(_ member: NativeSidebarMember, group: UUID, lifetime: UUID?, snapshot: DesktopSnapshot, feed: CurrentDesktopWindows,
                        intent: StageSidebarSelection = .member) {
        let admitted = canNavigate
        IndependentStageTrace.record("choose-group", ["window": member.key.number, "pid": member.key.pid,
            "group": group.uuidString, "canNavigate": admitted, "lifetimePresent": lifetime != nil,
            "stillGrouped": lifetime.map { feed.stillGroups(member, in: group, appearance: $0) } ?? false,
            "routesGroupChoice": feed.stageEngine.routesGroupChoice])
        guard admitted else { return }
        let owned = intent == .member && feed.stageEngine.routesGroupChoice
            ? feed.stageEngine.ownedMemberSelection(member, group: group, in: snapshot, feed: feed) : nil
        let returned = owned ?? (feed.stageEngine.routesGroupChoice
            ? feed.stageEngine.selectionForReturn(member, group: group, in: feed) : nil)
        if let captured = owned ?? (feed.stageEngine.isReturningSelection ? returned : nil) {
            // The current card can outlive its ordinary appearance while the
            // preceding switch seals its final confirmations. Queue the exact
            // original member; the held route supplies all fresh authority.
            var input = NativeSelectionPermit.inputCounters()
            let epoch = navigation.ownershipEpoch
            IndependentStageTrace.record("owned-member-selection-queued", ["window": member.key.number,
                "group": captured.group.uuidString, "member": captured.member.uuidString, "hostRevision": captured.revision])
            let feedback = selectionFeedback.begin(group: captured.group)
            navigation.submit(stage: true, needsInitialObservation: true, holdsObserverAdmissionUntilCompletion: true,
                              outcome: { _ in selectionFeedback.finish(feedback) }) { token in
                if try await feed.stageEngine.chooseReturnedSelection(captured, selection: intent, in: feed,
                    selectionToken: token, current: {
                        (stageSelectionRejection(in: feed) == nil) && navigation.isCurrent(token) && NativeSelectionPermit.inputCounters() == input
                    }, successor: { stageSelectionRejection(in: feed) == nil ? navigation.queuedGroupChoice(after: token, in: epoch) : nil },
                    initialObservationCompleted: { _ = navigation.completeInitialObservation(for: token, in: epoch) }) { return }
                guard let owned else { throw StageSwitchError.interrupted }
                try await feed.stageEngine.chooseOwnedMember(owned, in: feed, selectionToken: token, current: {
                    (stageSelectionRejection(in: feed) == nil) && navigation.isCurrent(token) && NativeSelectionPermit.inputCounters() == input
                }, inputChanged: {
                    (stageSelectionRejection(in: feed) == nil) && navigation.isCurrent(token) && NativeSelectionPermit.inputCounters() != input
                }, renewInput: {
                    guard stageSelectionRejection(in: feed) == nil, navigation.isCurrent(token) else { return false }
                    input = NativeSelectionPermit.inputCounters(); return true
                }, successor: { stageSelectionRejection(in: feed) == nil ? navigation.queuedGroupChoice(after: token, in: epoch) : nil },
                    initialObservationCompleted: { _ = navigation.completeInitialObservation(for: token, in: epoch) })
            }
            return
        }
        guard let lifetime, let requested = feed.selectionGroup(member, in: snapshot), requested.id == group,
              feed.stillIntendsGroup(member, group: requested, appearance: lifetime) else {
            selectionIssue = StageGroupError.staleBinding.localizedDescription
            return
        }
        if !feed.stageEngine.routesGroupChoice {
            guard intent == .member, feed.stillGroups(member, in: group, appearance: lifetime),
                  let observed = member.resolve(snapshot), let target = DesktopWindowTarget(observed, in: snapshot) else {
                selectionIssue = StageSwitchError.unavailable.localizedDescription
                return
            }
            selectWindow(target,snapshot:snapshot,lifetime:lifetime,member:member,group:group)
            return
        }
        var input = NativeSelectionPermit.inputCounters()
        let epoch = navigation.ownershipEpoch
        let feedback = selectionFeedback.begin(group: group)
        let tryVisibleMemberFocus: NativeSidebarNavigation.VisibleMemberFocus?
        if intent == .member, requested.verifiedActive == true, requested.members.count > 1,
           requested.needsReorganization != true, requested.needsAutomaticLayout != true {
            tryVisibleMemberFocus = { token in
                let valid: @MainActor () -> Bool = {
                    stageSelectionRejection(in: feed) == nil && navigation.isCurrent(token) &&
                        NativeSelectionPermit.inputCounters() == input &&
                        feed.stillIntendsGroup(member, group: requested, appearance: lifetime)
                }
                guard valid() else { throw StageSwitchError.interrupted }
                guard feed.stageEngine.routesGroupChoice else { throw StageSwitchError.unavailable }
                let focused = try feed.stageEngine.focusVisibleMember(member, group: requested, appearance: lifetime,
                                                                      in: feed, current: valid)
                if focused {
                    IndependentStageTrace.record("group-visible-member-focus-confirmed", [
                        "job": token.uuidString, "window": member.key.number])
                }
                return focused
            }
        } else { tryVisibleMemberFocus = nil }
        navigation.submit(stage:true, needsInitialObservation: true, holdsObserverAdmissionUntilCompletion: true,
                          tryVisibleMemberFocus: tryVisibleMemberFocus,
                          outcome: { _ in selectionFeedback.finish(feedback) }) { token in
            if let returned, try await feed.stageEngine.chooseReturnedSelection(returned, selection: intent, in: feed,
                selectionToken: token, current: {
                    (stageSelectionRejection(in: feed) == nil) && navigation.isCurrent(token) && NativeSelectionPermit.inputCounters() == input
                }, successor: { stageSelectionRejection(in: feed) == nil ? navigation.queuedGroupChoice(after: token, in: epoch) : nil },
                initialObservationCompleted: { _ = navigation.completeInitialObservation(for: token, in: epoch) }) { return }
            let intended: StageGroupDirectory.Group
            if intent == .member, let refreshed = feed.stageEngine.takeRetiredFocusGroup(for: token, original: requested,
                member: member, appearance: lifetime, in: feed) { intended = refreshed } else { intended = requested }
            var prepared = false, reportedRejection = false
            @MainActor func reject(_ reason: String, observedInput: [UInt32]? = nil) -> String {
                if !reportedRejection {
                    reportedRejection = true
                    IndependentStageTrace.record("group-job-rejected", ["job": token.uuidString,
                        "window": member.key.number, "reason": reason, "prepared": prepared,
                        "display": displayID as Any? ?? NSNull(),
                        "interactionVisible": display?.interactionVisible == true,
                        "departingPictures": feed.departingPictures != nil,
                        "expectedInput": input, "observedInput": observedInput as Any? ?? NSNull()])
                }
                return reason
            }
            @MainActor func rejection(ignoringInput: Bool = false) -> String? {
                if let reason = stageSelectionRejection(in: feed) { return reject(reason) }
                guard navigation.isCurrent(token) else { return reject("superseded") }
                if prepared {
                    guard feed.stillGroups(member, in: group, appearance: lifetime) else { return reject("preparedBindingChanged") }
                } else if !feed.stillIntendsGroup(member, group: intended, appearance: lifetime) {
                    return reject("originalGroupIntentChanged")
                }
                if !ignoringInput {
                    let observedInput = NativeSelectionPermit.inputCounters()
                    guard observedInput == input else { return reject("newHardwareInput", observedInput: observedInput) }
                }
                return nil
            }
            let valid: @MainActor () -> Bool = { rejection() == nil }
            let entryRejection = rejection()
            let currentAtEntry = entryRejection == nil
            IndependentStageTrace.record("group-job-start", ["window": member.key.number, "current": currentAtEntry,
                "entryDisposition": entryRejection ?? "current"])
            guard currentAtEntry else { throw StageSwitchError.interrupted }
            guard feed.stageEngine.routesGroupChoice else { throw StageSwitchError.unavailable }
            let selectionSnapshot = try await feed.stageEngine.prepareDisplaySelection(member, in: feed, current: valid) ?? snapshot
            guard valid() else { throw StageSwitchError.interrupted }
            if intent == .member, try feed.stageEngine.focusVisibleMember(member, group: intended, appearance: lifetime,
                                                                          in: feed, current: valid) {
                IndependentStageTrace.record("group-visible-member-focus-confirmed", ["job": token.uuidString, "window": member.key.number])
                return
            }
            if let cold = feed.stageEngine.coldOpeningCurrent() {
                let originalCurrent: @MainActor () -> Bool = {
                    if let original = member.originalWindow, let location = member.location {
                        return feed.tracks(original, at: location)
                    }
                    return true
                }
                if originalCurrent() {
                    let focused = try await DesktopWindowSelection.focusVisibleColdMember(member, in: selectionSnapshot,
                        current: { valid() && cold() && originalCurrent() }, timing: .init(id: token))
                    if focused { IndependentStageTrace.record("group-cold-focus-confirmed", ["job": token.uuidString, "window": member.key.number]) }
                }
            }
            // The first R4 directory starts after any early focus/raise. Its
            // opening, canary and rollback baseline therefore keep that choice.
            let fresh = try await feed.prepareGroupSelection(member, group: intended, appearance: lifetime, current: valid)
            guard valid() else { throw StageSwitchError.interrupted }
            if fresh.native?.catalogComplete == true {
                navigation.completeInitialObservation(for: token, in: epoch)
            }
            prepared = true
            IndependentStageTrace.record("group-job-fresh", ["window": member.key.number, "revision": fresh.revision])
            let handled = try await feed.stageEngine.groupChoice(group,member:member,selection:intent,in:feed,snapshot:fresh,current:valid,
                inputChanged: { rejection(ignoringInput: true) == nil && NativeSelectionPermit.inputCounters() != input },
                renewInput: {
                    guard rejection(ignoringInput: true) == nil else { return false }
                    input = NativeSelectionPermit.inputCounters(); return true
                }, successor: { stageSelectionRejection(in: feed) == nil ? navigation.queuedGroupChoice(after: token, in: epoch) : nil })
            IndependentStageTrace.record("group-job-result", ["window": member.key.number, "handled": handled])
            guard handled else { throw StageSwitchError.unavailable }
        }
    }

    private func nameLifetimes(_ group: StageGroupDirectory.Group, feed: CurrentDesktopWindows) -> [UUID] {
        group.members.compactMap { member in
            let key = member.windowHint
            return feed.groupLifetime(of: .init(pid: key.pid, birth: key.birth, number: key.number))
        }
    }

    private func openName(_ group: StageGroupDirectory.Group, member: NativeSidebarMember, feed: CurrentDesktopWindows) {
        guard canNavigate, navigation.idleGeneration != nil else { return }
        let lifetimes = nameLifetimes(group, feed: feed)
        guard lifetimes.count == group.members.count else { selectionIssue = StageGroupError.staleBinding.localizedDescription; return }
        groupName = group.name ?? ""
        nameEdit = .init(group: group, member: member, lifetimes: lifetimes)
    }

    private func saveName(_ edit: NameEdit, text: String) {
        guard canNavigate, let generation = navigation.idleGeneration,
              let feed = display?.pointer?.windowPreviews?.currentDesktop,
              let location = edit.member.location else { return }
        Task { @MainActor in
            do {
                guard canNavigate, navigation.idleGeneration == generation,
                      nameLifetimes(edit.group, feed: feed) == edit.lifetimes else {
                    throw StageGroupError.staleBinding
                }
                // Rename only the exact saved directory entry. The store checks its scope and
                // complete membership before committing; no window observation or capture drain
                // is needed for this metadata-only edit, and no dispatch authority is acquired.
                try feed.groups.rename(edit.group, in: .init(display: location.display, nativeSpace: location.spaceUUID), to: text)
                selectionIssue = nil
            } catch { selectionIssue = error.localizedDescription }
        }
    }

    private func editGroup(_ members: [NativeSidebarMember], change: @escaping @MainActor (DesktopSnapshot) throws -> Void) {
        guard canNavigate, let feed = display?.pointer?.windowPreviews?.currentDesktop else { return }
        selectionIssue = nil
        let lifetimes = members.compactMap { feed.lifetime(of: $0.key) }
        let input = NativeSelectionPermit.inputCounters()
        guard lifetimes.count == members.count else { selectionIssue = StageGroupError.staleBinding.localizedDescription; return }
        navigation.submit(selection: false, stage: true) { token in
            let current: @MainActor () -> Bool = {
                canNavigate && navigation.isCurrent(token) && input == NativeSelectionPermit.inputCounters() &&
                    zip(members, lifetimes).allSatisfy { feed.lifetime(of: $0.0.key) == $0.1 }
            }
            try await feed.stageEngine.prepareForGroupEdit(current: current)
            guard let fresh = await feed.readNow(), current(),
                  members.allSatisfy({ feed.groupWindow($0, in: fresh) != nil })
            else { throw StageGroupError.staleBinding }
            try change(fresh)
            if feed.stageEngine.routesGroupChoice, let selected = members.first,
               let window = feed.groupWindow(selected, in: fresh), let native = window.nativeSpace,
               let group = feed.groups.groups(in: .init(display: window.display, nativeSpace: native))
                .first(where: { $0.members.contains { $0.windowHint == window.identity } }) {
                guard current(), try await feed.stageEngine.groupChoice(group.id, member: selected, selection: .member,
                    in: feed, snapshot: fresh, current: current) else { throw StageSwitchError.interrupted }
            }
            feed.changed()
        }
    }

    private func place(_ pair: SidebarPairDrop, feed: CurrentDesktopWindows) {
        guard let tiling = feed.automaticTiling, canNavigate else { return }
        selectionIssue = nil
        let input = NativeSelectionPermit.inputCounters()
        navigation.submit(selection: false, stage: true) { token in
            let current: @MainActor () -> Bool = {
                canNavigate && navigation.isCurrent(token) && NativeSelectionPermit.inputCounters() == input
            }
            try await feed.stageEngine.prepareForGroupEdit(current: current)
            try await tiling.place(pair, allowed: current)
        }
    }

    private struct GalleryRun: Equatable {
        let display: String?, visible: Bool, permitted: Bool, generation: UInt64
    }

    private struct AppleObservation: Equatable { let display: String?, visible: Bool }
    private struct AppleCardIdentity: Hashable {
        let group: String, session: UUID, display: String, home: UUID?, topology: String
    }

    private func badgeRows(_ windows: [WindowObservation], in snapshot: DesktopSnapshot, on screen: DisplayObservation) -> [WindowObservation] {
        guard snapshot.native?.stageManagerEnabled == true else { return windows }
        let members = Set(appleStages.groups.flatMap(\.members))
        return snapshot.windows.filter { $0.displayID == screen.id && DesktopWindowKey($0).map(members.contains) == true }
    }

    private func appleWorksets(_ snapshot: DesktopSnapshot, screen: DisplayObservation, width: CGFloat) -> some View {
        let rows = Dictionary(uniqueKeysWithValues: DesktopWindowRow.rows(snapshot.windows.filter { $0.displayID == screen.id })
            .map { ($0.id, $0.window) })
        let feed = display?.pointer?.windowPreviews?.currentDesktop
        let live = currentCardsPresented && !navigation.stageOwnsWindowDispatch()
        let home = snapshot.scopes.first { $0.displayID == screen.id }?.records.first(where: \.isCurrent)?.ordinaryUUID
        return ForEach(appleStages.groups) { group in
            AppleNativeStageCard(group: group, snapshot: snapshot, screen: screen, width: width,
                pictureHeight: settings.measures[.spaceRowHeight]?.points(in: width) ?? width * 0.5,
                border: settings.points(.borderWidth, in: width),
                fontSize: settings.readableFontSize(.labelSize, in: display?.referenceHeight ?? 600) ?? 10, rows: rows,
                badges: appBadges, gallery: display?.pointer?.windowPreviews?.gallery, permitted: picturesPresented,
                interactive: live && appleStages.acceptsSelection(group),
                currentNativeStripItem: currentCardsPresented && appleStages.ready && group.evidence == .nativeStripItem,
                lifetime: { feed?.departingPictures?.appearances[$0] ?? feed?.lifetime(of: $0) }, choose: { window in
                    guard live, currentCardsAcceptInput, let admitted = appleStages.selection(for: group) else { return }
                    #if DEBUG
                    guard AppleStageMergeFixture.takeFocusCard(group) else { return }
                    #endif
                    let input = NativeSelectionPermit.inputCounters()
                    navigation.submit { token in
                        try await appleStages.choose(group, window: window, after: admitted.predecessor, repeatCard: true, current: {
                            currentCardsAcceptInput && displayingAppleStages && navigation.isCurrent(token) && !navigation.stageOwnsWindowDispatch() &&
                                input == NativeSelectionPermit.inputCounters()
                        })
                    }
                }, previewSize: previewSize, glass: settings.glass)
                .modifier(appleDropTarget(group, in: snapshot, displayID: screen.id, enabled: live && appleStages.mergeAvailable))
                .id(AppleCardIdentity(group: group.id, session: snapshot.sessionID, display: screen.id, home: home,
                                      topology: snapshot.topologyFingerprint))
        }
    }

    private func appleDropTarget(_ group: AppleNativeStages.Group, in snapshot: DesktopSnapshot, displayID: String,
                                 enabled: Bool) -> AppleStageDropTarget {
        let renderedHome = snapshot.scopes.first(where: { $0.displayID == displayID })?.records.first(where: \.isCurrent)
        let session = snapshot.sessionID, topology = snapshot.topologyFingerprint
        func scope() -> AppleNativeStageDrag.Scope? {
            guard currentCardsAcceptInput, displayingAppleStages, !navigation.stageOwnsWindowDispatch(),
                  let fresh = rawOverview, fresh.sessionID == session,
                  fresh.topologyFingerprint == topology, appleStages.matches(fresh, display: displayID),
                  let home = fresh.scopes.first(where: { $0.displayID == displayID })?.records.first(where: \.isCurrent),
                  let desktop = home.ordinaryUUID, desktop == renderedHome?.ordinaryUUID, home.id == renderedHome?.id else { return nil }
            return .init(session: fresh.sessionID, display: displayID, desktop: desktop, record: home.id, topology: fresh.topologyFingerprint)
        }
        func lifetime(_ key: DesktopWindowKey) -> UUID? {
            display?.pointer?.windowPreviews?.currentDesktop?.lifetime(of: key)
        }
        return AppleStageDropTarget(enabled: enabled, begin: {
            guard enabled, appleStages.mergeAvailable, let scope = scope(),
                  let ticket = appleDrag.begin(group, scope: scope, intent: navigation.generation,
                                               groups: appleStages.groups, lifetime: lifetime) else { return NSItemProvider() }
            return ticket.provider()
        }, drop: { ticket in
            guard enabled, appleStages.mergeAvailable, let home = scope(),
                  let source = appleDrag.consume(ticket, into: group, scope: home, intent: navigation.generation,
                                                 groups: appleStages.groups, lifetime: lifetime) else { return false }
            let members = source.members + group.members
            let appearances = members.compactMap(lifetime)
            guard appearances.count == members.count else { return false }
            let input = NativeSelectionPermit.inputCounters()
            navigation.submit { token in
                let current: @MainActor () -> Bool = {
                    navigation.isCurrent(token) && scope() == home && members.compactMap(lifetime) == appearances
                }
                guard current(), appleStages.mergeAvailable,
                      appleStages.groups.contains(source), appleStages.groups.contains(group),
                      input == NativeSelectionPermit.inputCounters() else { return }
                try await appleStages.merge(source, into: group, current: current)
            }
            return true
        })
    }

    private func windowList(_ windows: [WindowObservation], snapshot: DesktopSnapshot, screen: DisplayObservation,
                            width: CGFloat, source: NativeSidebarDestination?, now: Date, uptime: TimeInterval) -> some View {
        let previews = display?.pointer?.windowPreviews
        let gallery = previews?.gallery
        let visible = display?.interactionVisible == true && !host.configuration.surfaceHidden
        let pictures = visible && host.configuration.showsWindowThumbnails
        let permitted = pictures && WindowOverviewAccess.shared.grants.contains(.thumbnails)
        var captured = gallery?.capturedSizes(for: windows, in: snapshot, permitted: permitted) ?? [:]
        if pictures, let proof = previews?.binding, captured[proof.number] == nil,
           let window = windows.first(where: { $0.metadata?.number == proof.number }),
           let target = DesktopWindowTarget(window, in: snapshot), selectedPicture(for: target) != nil {
            captured[proof.number] = CGSize(width: proof.bounds.width, height: proof.bounds.height)
        }
        let thumbnailLayout = DesktopWindowThumbnailLayout(display: screen, capturedSizes: captured)
        let labelSize = settings.readableFontSize(.labelSize, in: display?.referenceHeight ?? 600) ?? 10
        let siblingsByApp = Dictionary(grouping: windows, by: { $0.metadata?.pid })
        let feed = previews?.currentDesktop
        let members = source.map { dest in windows.compactMap { NativeSidebarMember($0, source: dest) } } ?? []
        let visibleGroups = feed?.departingPictures?.groups[screen.id] ?? feed?.visibleGroups(in: snapshot, on: screen) ?? [:]
        // Reuse this render's presentation state across rows. Actual selection,
        // placement and drag preparation still perform their fresh action checks.
        let rowNavigationAvailable = navigationPresented
        return SpacePreviewCardStrip(horizontal: horizontal, cardWidth: width) {
            ForEach(DesktopWindowRow.rows(windows)) { row in
                let window = row.window
                let badge = appBadges[row.id]
                let siblings = siblingsByApp[window.metadata?.pid] ?? []
                let ordinal = siblings.firstIndex(of: window).map { $0 + 1 } ?? 1
                let name = badge?.name ?? "窗口"
                let label = siblings.count > 1 ? "\(name) · \(ordinal)" : name
                let target = DesktopWindowTarget(window, in: snapshot)
                let liveTarget = DesktopWindowTarget.preview(window, in: snapshot, now: now, uptime: uptime)
                let lifetime = target.flatMap { previews?.currentDesktop?.lifetime(of: $0.key) }
                let pictureLimit = CGSize(width: width, height: settings.measures[.spaceRowHeight]?.points(in: width) ?? width * 0.5)
                let pictureSize = thumbnailLayout.fittedSize(for: window, width: width, heightLimit: pictureLimit.height)
                let member = target.flatMap { _ in source.flatMap { NativeSidebarMember(window, source: $0) } }
                let group = member?.location.flatMap { visibleGroups[$0.window] }
                let chooseCurrent: @MainActor () -> Void = {
                    IndependentStageTrace.record("current-card-press", ["window": row.id.number, "pid": row.id.pid,
                        "navigationPresented": navigationPresented, "feedPresent": feed != nil, "memberPresent": member != nil,
                        "visibleGroup": group?.id.uuidString ?? "none", "memberCount": group?.members.count ?? 0,
                        "appearancePresent": lifetime != nil, "routesGroupChoice": feed?.stageEngine.routesGroupChoice == true])
                    if let feed, feed.stageEngine.routesGroupChoice {
                        guard let member, let requested = feed.selectionGroup(member, in: snapshot) else {
                            selectionIssue = StageGroupError.staleBinding.localizedDescription
                            return
                        }
                        choose(member, group:requested.id, lifetime:lifetime, snapshot:snapshot, feed:feed)
                    } else if let target {
                        selectWindow(target, snapshot:snapshot, lifetime:lifetime)
                    }
                }
                if let member, let group, group.members.count > 1, let feed {
                    let keys = Set(group.members.map(\.windowHint))
                    if members.first(where: { $0.location.map { keys.contains($0.window) } == true })?.key == member.key {
                        let grouped = windows.filter { w in NativeSidebarMember(w, source: member.source)?.location.map { keys.contains($0.window) } == true }
                        let preferred = group.focusMember().flatMap { saved in
                            members.first(where: { $0.location?.window == saved.windowHint })
                        }
                        let preferredLifetime = preferred.flatMap { feed.lifetime(of: $0.key) }
                        NativeWindowGroupCard(destination: member.source, display: screen,
                            feed: feed, badges: Dictionary(uniqueKeysWithValues: grouped.compactMap { w in
                                DesktopWindowKey(w).flatMap { appBadges[$0] }.map { (w.id, $0) }
                            }), gallery: gallery,
                            permitted: permitted, workArea: workArea(for: screen),
                            select: { choose($0, group: group.id, lifetime: $1, snapshot: snapshot, feed: feed) },
                            selectGroup: rowNavigationAvailable && feed.stageEngine.offersGroupSelection(on: member.source) ? {
                                guard let preferred, feed.stageEngine.offersGroupSelection(on: member.source) else { return }
                                choose(preferred, group: group.id, lifetime: preferredLifetime, snapshot: snapshot, feed: feed, intent: .group)
                            } : nil,
                            id: group.id, name: group.name, windows: grouped, snapshot: snapshot,
                            place: { place($0, feed: feed) }, remove: { chosen in
                                editGroup([chosen]) { fresh in
                                    guard let w = feed.groupWindow(chosen, in: fresh) else { throw StageGroupError.staleBinding }
                                    try feed.groups.detach(w, from: group.id)
                                }
                            }, rename: { openName(group, member: member, feed: feed) }, dissolve: {
                                let enrolled = members.filter { $0.location.map { keys.contains($0.window) } == true }
                                guard enrolled.count == group.members.count else { selectionIssue = StageGroupError.staleBinding.localizedDescription; return }
                                editGroup(enrolled) { fresh in
                                    guard let w = feed.groupWindow(member, in: fresh),
                                          let current = feed.visibleGroups(in: fresh, on: screen)[w.identity],
                                          current.id == group.id, current.members.map(\.id) == group.members.map(\.id) else { throw StageGroupError.staleBinding }
                                    try feed.groups.dissolve(group.id, on: w.display)
                                }
                            }, previewSize: previewSize, glass: settings.glass,
                            selected: selectedGroup(group.id, source: member.source, feed: feed),
                            pending: selectionFeedback.isPending(group.id))
                            .id(group.id)
                    }
                } else {
                    CurrentWindowCard(label: group?.name ?? label, badge: badge, size: pictureSize, pictureLimit: pictureLimit, target: liveTarget, key: row.id,
                        gallery: gallery, permitted: permitted, border: settings.points(.borderWidth, in: width),
                        fontSize: labelSize, selected: { pictures && target?.present(in: overview) == true ? selectedPicture(for: target) : nil },
                        describe: { cardDescription(window, within: screen, size: pictureSize, index: row.index, source: $0) },
                        select: { chooseCurrent() },
                        selectable: target != nil, groupHistory:{
                            group.flatMap { gallery?.observedImage(row.id,group:$0.id,snapshot:snapshot,permitted:permitted) }
                        }, spacePreview: SpacePreviewPresentation(displayFrame: screen.frame,
                            windowFrame: SpacePreviewGeometry.frame(of: window, on: screen), size: previewSize, settings: settings.glass,
                            selected: group.map { value in
                                guard let displayID = UUID(uuidString: screen.id), let source else { return false }
                                return feed?.groups.activeGroup(in: .init(display: displayID, nativeSpace: source.uuid)) == value.id
                            } ?? false,
                            // An owned member may outlive its visible group projection.
                            // Resolve only its pending feedback through the original group.
                            pending: selectionFeedback.pending != nil &&
                                (group ?? member.flatMap { feed?.selectionGroup($0, in: snapshot) })
                                    .map { selectionFeedback.isPending($0.id) } == true))
                    .modifier(SidebarWindowDragAndDrop(member: rowNavigationAvailable ? member : nil, lifetime: lifetime,
                        width: width, feed: feed,
                        select: { chooseCurrent() },
                        place: { pair in if let feed { place(pair, feed: feed) } },
                        prepare: { if let target { prepareSwitch(target, in: snapshot) } }))
                    .contextMenu {
                        if let member, let feed, member.source.kind == .ordinary {
                            if let group {
                                Button("命名窗口组…") { openName(group, member: member, feed: feed) }
                            }
                            if let w = feed.groupWindow(member, in: snapshot), feed.groups.needsRebinding(w) {
                                Button("重新关联此窗口到已保存的调度组") {
                                    editGroup([member]) { fresh in
                                        guard let current = feed.groupWindow(member, in: fresh), current.lifetime == w.lifetime
                                        else { throw StageGroupError.staleBinding }
                                        try feed.groups.rebind(current)
                                    }
                                }
                            }
                            if let w = feed.groupWindow(member, in: snapshot), feed.groups.needsReassignment(w) {
                                Button("将此窗口归入当前屏幕和桌面") {
                                    editGroup([member]) { fresh in
                                        guard let current = feed.groupWindow(member, in: fresh) else { throw StageGroupError.staleBinding }
                                        try feed.groups.assignToObservedDisplay(current)
                                    }
                                }
                            }
                            ForEach(Array(windows.enumerated()), id: \.element.id) { i, other in
                                if let second = NativeSidebarMember(other, source: member.source), second.key != member.key {
                                    Button("与 \(DesktopWindowKey(other).flatMap { appBadges[$0]?.name } ?? "窗口") · \(i + 1) 组合") {
                                        editGroup([member, second]) { try feed.join(member, second, in: $0) }
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("本屏窗口，\(windows.count) 扇")
        .task(id: host.bus.desktop?.revision) {
            if let previews, previews.binding?.display == screen.id { await previews.validate(host.bus.desktop) }
        }
    }

    private func selectedPicture(for target: DesktopWindowTarget?) -> CGImage? {
        guard let target, let previews = display?.pointer?.windowPreviews, let proof = previews.binding,
              let issued = host.bus.desktop, proof.matchesRosterTarget(target, issued: issued) else { return nil }
        return previews.image(in: issued)
    }

    private func cardDescription(_ window: WindowObservation, within screen: DisplayObservation, size: CGSize?,
                                 index: Int, source: String) -> String {
        guard let size else { return "窗口尺寸待核对" }
        let pixels = "\(source)，预览 \(Int(size.width.rounded())) × \(Int(size.height.rounded())) pt"
        guard let m = window.metadata,
              m.hasCatalogGeometry == true || (m.axStandardWindowNumber == m.number && m.presentation == .confirmed) else {
            return pixels + "，窗口位置待核对"
        }
        let geometry = Self.windowDescription(index: index, frame: window.bounds,
                                             within: SurfaceRect(width: screen.frame.width, height: screen.frame.height))
        return pixels + "，" + geometry
    }

    private func prepareSwitch(_ target: DesktopWindowTarget, in snapshot: DesktopSnapshot, operation: UUID? = nil) {
        guard let previews = display?.pointer?.windowPreviews else { return }
        navigation.windowSwitch.prepare(target, snapshot: snapshot, previews: previews, operation: operation,
            allowed: { canNavigate && host.configuration.showsWindowThumbnails })
    }

    private func selectWindow(_ target: DesktopWindowTarget, snapshot: DesktopSnapshot, lifetime: UUID?,
                              member: NativeSidebarMember? = nil, group: UUID? = nil) {
        let timing = WindowFocusTiming.begin()
        guard canNavigate, snapshot.native != nil, let previews = display?.pointer?.windowPreviews else { return }
        let generation = previews.gallery.generation
        let feed = previews.currentDesktop
        let userInput = NativeSelectionPermit.inputCounters()
        let visibility = previews.visibilityGeneration[target.display]
        func stillCurrent() -> Bool {
            guard canNavigate, navigation.dispatchAvailable, host.isRunning, !host.configuration.surfaceHidden, display?.interactionVisible == true,
                  display?.id == target.display else { return DesktopWindowSelection.refusedCurrentCard("display or sidebar") }
            guard feed == nil || (lifetime != nil && feed?.lifetime(of: target.key) == lifetime) else {
                return DesktopWindowSelection.refusedCurrentCard("window lifetime")
            }
            if let group {
                guard let member, let lifetime, feed?.stillGroups(member, in: group, appearance: lifetime) == true,
                      feed?.stageEngine.blocksWindowDispatch == false else {
                    return DesktopWindowSelection.refusedCurrentCard("group membership or window ownership")
                }
            }
            if let original = member?.originalWindow, let location = member?.location, feed?.tracks(original, at: location) != true {
                return DesktopWindowSelection.refusedCurrentCard("group window identity")
            }
            guard generation == previews.gallery.generation, visibility == previews.visibilityGeneration[target.display] else {
                return DesktopWindowSelection.refusedCurrentCard("visibility generation")
            }
            guard target.remainsSelection(in: overview) else { return DesktopWindowSelection.refusedCurrentCard("roster target") }
            guard WindowContentPreview.sessionAvailable() else { return DesktopWindowSelection.refusedCurrentCard("console session") }
            guard NativeSelectionPermit.inputCounters() == userInput else { return DesktopWindowSelection.refusedCurrentCard("new input") }
            return true
        }
        guard target.present(in: overview), stillCurrent() else { selectionIssue = "桌面已变化，请重新选择。"; return }
        selectionIssue = nil
        navigation.submit(prepare: { prepareSwitch(target, in: snapshot, operation: timing.id) }) { token in
            let isLatest = { navigation.isCurrent(token) }
            let verifySpace: (() async -> Bool)? = previews.currentDesktop.map { feed in
                { target.remainsSelection(in: await feed.readNow()) }
            }
            do {
                let path = try await DesktopWindowSelection.select(target, deadline: ProcessInfo.processInfo.systemUptime + 5,
                    verifySpace: verifySpace, stillCurrent: { isLatest() && stillCurrent() }, timing: timing,
                    beforeFocus: { navigation.windowSwitch.beforeFocus(timing.id, current: { isLatest() && stillCurrent() }) })
                if isLatest() { selectionIssue = path.focusNotice }
            } catch {
                navigation.windowSwitch.cancel(timing.id)
                // An explicitly superseded choice must not clear the newer pending click.
                if isLatest() { throw error }
            }
        }
    }

    static func windowDescription(index: Int, frame: SurfaceRect, within desktop: SurfaceRect) -> String {
        func percent(_ extent: Double, of total: Double) -> Int { Int((extent / total * 100).rounded()) }
        let left = percent(frame.x - desktop.x, of: desktop.width)
        let top = percent(frame.y - desktop.y, of: desktop.height)
        return "窗口 \(index + 1)，左距 \(left)%，上距 \(top)%，宽 \(percent(frame.width, of: desktop.width))%，高 \(percent(frame.height, of: desktop.height))%"
    }

    private struct BadgeRefresh: Equatable {
        let session: UUID, members: [DesktopWindowKey], visible: Bool
    }


}

extension PreviewWindowBinding {
    /// The selected still was issued by the full reader; the fast roster has an independent session.
    func matchesRosterTarget(_ target: DesktopWindowTarget, issued: DesktopSnapshot) -> Bool {
        if case .known(let a) = membership, case .known(let b) = target.membership, Set(a) != Set(b) { return false }
        return session == issued.sessionID && topology == issued.topologyFingerprint && topology == target.topology &&
            display == target.display && pid == target.key.pid && birth == target.key.birth && number == target.key.number &&
            bounds == target.frame && (currentRecord == nil || currentRecord?.id == target.current)
    }
}
