import SwiftUI
import FCDomain
import FCUI

/// Which multisig group the co-sign sheet is open for. A wrapper
/// rather than a bare `String?` so `.sheet(item:)` can key on it.
private struct SigningGroup: Identifiable {
    let fid: String
    var id: String { fid }
}

/// The unlocked landing screen, laid out as Freer for Android lays out
/// its `HomeActivity`: the app's name and the header buttons, the live
/// FID's card, the getting-started checklist while a step is left, and
/// under them a three-column grid of tiles — one per thing the app does.
///
/// **This screen is also the overview.** The Mac has a pane that says
/// what is waiting; Android says it on the grid itself, as a count on the
/// corner of the tile that holds it, and so does this: unread chats and
/// Cmail, cashes not yet looked at, and a line above the grid for a DOCK
/// that has stopped delivering until it is paid.
///
/// **A tile pushes a pane.** Each pane is the Mac app's, where the same
/// list is a sidebar; a phone has no room for a sidebar beside its
/// detail, so the grid is the sidebar and the navigation stack is the
/// detail column. ``AppState/selectedPane`` stays the single place that
/// says which pane is open, so everything that already steers by it —
/// the checklist opening Chat on its Squares tab, an identity switch
/// falling back from a pane the new identity cannot use — steers this
/// screen too, unchanged. Its `.overview` is this grid.
struct HomeView: View {
    @Environment(AppState.self) private var appState

    /// The pane on screen, if any. Empty is the grid itself.
    @State private var path: [WalletPane] = []

    @State private var showQrTool = false
    @State private var showReceive = false
    @State private var showPersonMenu = false
    @State private var showAddWatched = false
    @State private var showSetMaster = false
    @State private var showAddServants = false
    @State private var showCreateMultisig = false
    @State private var showAddMultisig = false
    @State private var showBackupPrikey = false
    /// The backup sheet asked for the master carve. Two sheets hang off this
    /// same view, so the second is opened from the first's `onDismiss` —
    /// asking for it while the backup sheet is still on screen drops it.
    @State private var setMasterAfterBackup = false
    /// The same hand-over, from the person menu to whichever sheet one of
    /// its rows asked for: on a phone the menu is itself a sheet, and the
    /// next one can only go up once it has come down.
    @State private var afterPersonMenu: (() -> Void)?
    /// The group a co-sign sheet is open for. Identifiable-by-value so
    /// the sheet is rebuilt when the group changes.
    @State private var signingGroup: SigningGroup?
    /// One-line result of the last person-menu action, shown as a
    /// banner. The sheet that started it is gone by the time the
    /// answer arrives, so it has nowhere else to land.
    @State private var identityNote: String?

    /// What the tiles' corners count. Read from local stores, so it is
    /// right offline and costs nothing to read again.
    @State private var badges = HomeBadges()
    /// The DOCK whose top-up sheet is open.
    @State private var toppingUp: DockRegistry.Unpaid?
    /// Per chat mode: whether the DOCKs behind its tile have answered.
    @State private var dockHealth: [ImType: DockRegistry.Health] = [:]
    /// This screen's cash sync: nil before it has been tried.
    @State private var cashSync: DockRegistry.Health?
    /// A failed mark that was tapped: what failed, and how to retry it.
    @State private var statusPrompt: StatusPrompt?
    /// The getting-started card's own height; zero once it has gone.
    @State private var checklistHeight: CGFloat = 0

    var body: some View {
        if let session = appState.activeSession {
            content(for: session)
        } else {
            // Defensive: shouldn't happen — the router only shows
            // this view when activeSession is non-nil.
            VStack {
                Text("No active session.")
                Button("Back to vault") { appState.lockAll() }
            }
            .padding()
        }
    }

    // MARK: - shell

    @ViewBuilder
    private func content(for session: ActiveSession) -> some View {
        NavigationStack(path: $path) {
            ScrollView {
                grid(for: session)
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                    .padding(.bottom, 24)
            }
            // Android's grid opens scrolled to its end, where the thumb
            // is, and sits there when it is shorter than the screen.
            .defaultScrollAnchor(.bottom)
            .accessibilityIdentifier("home.grid")
            // The title row, the live FID's card and the checklist stay
            // put while only the grid scrolls, as Android pins them above
            // its icon container.
            .safeAreaInset(edge: .top, spacing: 0) {
                VStack(alignment: .leading, spacing: 12) {
                    header(for: session)
                    PaneHeader(session: session)
                    // Pinned as on Android, but never more than a third
                    // of the screen: past that it scrolls on its own, and
                    // the grid keeps room for its rows.
                    ScrollView {
                        // The stack is there even when the card is not, so
                        // a card that goes away reports a height of zero
                        // instead of leaving its gap.
                        VStack(spacing: 0) { GettingStartedCard(session: session) }
                            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: {
                                checklistHeight = $0
                            }
                    }
                    .frame(height: min(checklistHeight, UIScreen.main.bounds.height / 3))
                    .scrollBounceBehavior(.basedOnSize)
                    baseNotice
                    dockNotices
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 8)
                .background(.bar)
                // For the UI tests: a tile scrolled under here is not
                // on screen, whatever XCUITest's hit test says.
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("home.pinned")
            }
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: WalletPane.self) { pane in
                detail(pane, for: session)
                    // Rebuild the pane when the live FID switches so it
                    // refreshes for the new identity (onAppear re-runs) —
                    // the analogue of Android's post-switch
                    // `refreshCidInfoAsync`.
                    .id(appState.liveFid)
                    .environment(\.paneIdentityHidden, true)
                    .navigationTitle(title(of: pane))
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        // The title at the left end, as Android's toolbar
                        // has it; the centre, where iOS would put it, is
                        // left empty.
                        ToolbarItem(placement: .topBarLeading) {
                            Text(title(of: pane))
                                .font(.title3.weight(.semibold))
                                .lineLimit(1)
                                // Its own width, whatever the bar would
                                // rather give it: the identity chip is
                                // the one that gives way.
                                .fixedSize()
                                .accessibilityAddTraits(.isHeader)
                        }
                        .plainToolbarItem()
                        ToolbarItem(placement: .principal) { Text("") }
                        ToolbarItem(placement: .topBarTrailing) {
                            LiveIdentityChip(session: session) { path = [] }
                        }
                        .plainToolbarItem()
                    }
            }
        }
        .safeAreaInset(edge: .bottom) { identityNoteBanner }
        // Something other than a tile chose a pane.
        .onChange(of: appState.selectedPane) { _, pane in
            let push = appState.consumePushFlag()
            // Already on top: a Back that popped to it, or a second tap.
            if path.last == pane || (pane == .overview && path.isEmpty) { return }
            // A pane opened from another pane goes on top of it, so its
            // Back returns there; anything else replaces the stack.
            let wanted: [WalletPane] = pane == .overview ? [] : (push ? path + [pane] : [pane])
            if path != wanted { path = wanted }
        }
        // Back to the grid. Said to the app state too, so that tapping
        // the same tile again is a change it can see.
        .onChange(of: path) { was, now in
            // Back to the grid, or to the pane underneath.
            let top = now.last ?? .overview
            if appState.selectedPane != top {
                appState.selectedPane = top
            }
            // Going in, the cashes in the cache are about to be shown;
            // coming out, so are the ones the pane fetched meanwhile.
            if was.last == .cash || now.last == .cash {
                SeenCashes.markAllSeen(for: session)
            }
            if now.isEmpty {
                Task { await refresh(session) }
            }
        }
        // On arrival, and again for each identity lived as.
        .task(id: appState.liveFid) { await refresh(session) }
        // A background collect filed something.
        .onChange(of: appState.inboxRevision) { _, _ in reloadBadges(session) }
        // A collect ended, or the DOCKs behind the tiles changed.
        .onChange(of: appState.connectionRevision) { _, _ in
            Task { await reloadDockHealth(session) }
        }
        // The cash sync needs BASE: on a fresh unlock the home screen is up
        // before the connection is, and its first try only met the stub.
        .onChange(of: appState.baseConnection?.service) { _, service in
            if service != nil, cashSync != .ok, cashSync != .loading {
                Task { await refreshCash(session) }
            }
        }
        .confirmationDialog(
            statusPrompt?.title ?? "",
            isPresented: Binding(get: { statusPrompt != nil }, set: { if !$0 { statusPrompt = nil } }),
            titleVisibility: .visible,
            presenting: statusPrompt
        ) { prompt in
            Button(String(localized: "Retry")) { retry(prompt.target, session) }
            Button(String(localized: "Cancel"), role: .cancel) {}
        } message: { prompt in
            Text(prompt.detail)
        }
        .onChange(of: appState.followingUnread) { _, _ in reloadBadges(session) }
        .sheet(item: $toppingUp) { unpaid in
            DockTopUpSheet(session: session, unpaid: unpaid, onClose: { toppingUp = nil })
        }
        .sheet(isPresented: $showQrTool) {
            QrToolSheet { showQrTool = false }
        }
        .sheet(isPresented: $showReceive) {
            QrDisplaySheet(title: String(localized: "Receive"), content: session.liveFid) { showReceive = false }
        }
        .sheet(isPresented: $showPersonMenu, onDismiss: {
            let next = afterPersonMenu
            afterPersonMenu = nil
            next?()
        }) {
            personMenu(for: session)
        }
        .sheet(isPresented: $showAddWatched) {
            AddWatchedFidSheet(session: session) { _ in
                showAddWatched = false
            } onCancel: {
                showAddWatched = false
            }
        }
        .sheet(isPresented: $showSetMaster) {
            SetMasterSheet(session: session) { txid in
                showSetMaster = false
                appState.bumpIdentityRevision()
                Task { await appState.refreshLiveFidInfo() }
                identityNote = String(localized: "Master carve broadcast — \(txid.elidingMiddle(head: 8, tail: 8)). It takes effect when the block confirms.")
            } onCancel: {
                showSetMaster = false
            }
        }
        .sheet(isPresented: $showCreateMultisig) {
            CreateMultisigSheet(session: session) { info in
                showCreateMultisig = false
                appState.bumpIdentityRevision()
                identityNote = String(localized: "Created \(info.fid.elidingMiddle(head: 8, tail: 8)). Give every member its redeem script — without it the group's coins cannot be moved.")
            } onCancel: {
                showCreateMultisig = false
            }
        }
        .sheet(isPresented: $showAddMultisig) {
            AddMultisigSheet(session: session) { count in
                showAddMultisig = false
                appState.bumpIdentityRevision()
                identityNote = count == 1
                    ? String(localized: "Added 1 multisig group.")
                    : String(localized: "Added \(count) multisig groups.")
            } onCancel: {
                showAddMultisig = false
            }
        }
        .sheet(item: $signingGroup) { target in
            SignMultisigTxSheet(session: session, groupFid: target.fid) { txid in
                signingGroup = nil
                identityNote = String(localized: "Broadcast \(txid.elidingMiddle(head: 8, tail: 8)).")
            } onCancel: {
                signingGroup = nil
            }
        }
        .sheet(isPresented: $showAddServants) {
            AddServantsSheet(session: session) { count in
                showAddServants = false
                appState.bumpIdentityRevision()
                identityNote = count == 1
                    ? String(localized: "Added 1 servant.")
                    : String(localized: "Added \(count) servants.")
            } onCancel: {
                showAddServants = false
            }
        }
        .onChange(of: appState.setMasterRequested) { _, requested in
            if requested {
                showSetMaster = true
                appState.consumeSetMasterRequest()
            }
        }
        .onChange(of: appState.backupPrikeyRequested) { _, requested in
            if requested {
                showBackupPrikey = true
                appState.consumeBackupPrikeyRequest()
            }
        }
        .sheet(isPresented: $showBackupPrikey, onDismiss: {
            if setMasterAfterBackup {
                setMasterAfterBackup = false
                appState.openSetMaster()
            }
        }) {
            BackupPrikeySheet(session: session) {
                showBackupPrikey = false
                appState.markPrikeyBackedUp()
                identityNote = String(localized: "Backup recorded. The reminder stops — the copy itself is yours to keep safe.")
            } onLater: {
                showBackupPrikey = false
            } onSetMaster: {
                // Nothing is recorded as backed up: the master is only a
                // backup once the chain confirms the carve, and the checklist
                // reads that from the record itself.
                setMasterAfterBackup = true
                showBackupPrikey = false
            }
        }
        // One details page for every FID a pane draws. The panes and
        // the FID bar reach it through `@Environment(\.inspectFid)`;
        // sheets that show FIDs of their own install their own host,
        // because a sheet cannot present a second sheet from here.
        .fidDetailsHost(session: session)
    }

    // MARK: - header

    /// Android's title row: the name on the left, the app-wide buttons on
    /// the right. They sit here rather than in a navigation bar because
    /// the grid is the app's front door, not a page with a title.
    private func header(for session: ActiveSession) -> some View {
        HStack(spacing: 4) {
            Text("Freer")
                .font(.system(size: 32, weight: .bold))
                .foregroundStyle(Color.accentColor)
            Spacer()
            headerButton("qrcode.viewfinder", label: String(localized: "QR — scan or make QR codes")) {
                showQrTool = true
            }
            settingsMenu
            Button {
                showPersonMenu = true
            } label: {
                FidAvatarView(fid: session.liveFid, size: 28)
                    .frame(width: 44, height: 44)
            }
            .accessibilityLabel(Text("Identity — switch the live FID"))
            headerButton("lock.fill", label: String(localized: "Lock vault")) {
                appState.lockAll()
            }
        }
        .padding(.top, 8)
    }

    private func headerButton(_ systemImage: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 20))
                .frame(width: 44, height: 44)
        }
        .foregroundStyle(.secondary)
        .accessibilityLabel(label)
    }

    /// Android's settings menu: one row per settings screen, then the
    /// two screens about the app's own business that are not worth a
    /// tile — who is asking for a first FCH, and what the app has logged.
    private var settingsMenu: some View {
        Menu {
            Section {
                ForEach(SettingsPage.allCases) { page in
                    Button {
                        appState.openSettings(page)
                    } label: {
                        Label(page.title, systemImage: page.systemImage)
                    }
                }
            }
            Section {
                Button {
                    appState.openBackupPrikey()
                } label: {
                    Label("Back up prikey…", systemImage: "key.viewfinder")
                }
                // Only there while an unfinished list is put away.
                if appState.canUnhideOnboarding {
                    Button {
                        appState.setOnboardingHidden(false)
                    } label: {
                        Label("Getting started", systemImage: "flag.checkered")
                    }
                }
            }
            Section {
                Button {
                    appState.openFirstFchBoard()
                } label: {
                    // Counted only for an identity that asked to be told.
                    let waiting = appState.newcomersWaiting
                    Label(
                        waiting > 0
                            ? String(localized: "First FCH") + " (\(waiting))"
                            : String(localized: "First FCH"),
                        systemImage: WalletPane.helpBeginners.systemImage
                    )
                }
                Button {
                    appState.selectedPane = .logs
                } label: {
                    Label(WalletPane.logs.title, systemImage: WalletPane.logs.systemImage)
                }
            }
        } label: {
            Image(systemName: "gearshape")
                .font(.system(size: 20))
                .frame(width: 44, height: 44)
                .overlay(alignment: .topTrailing) {
                    CountBadge(count: appState.newcomersWaiting)
                        .offset(x: -2, y: 4)
                }
        }
        .foregroundStyle(.secondary)
        .accessibilityLabel(Text("Settings"))
    }

    /// A pane's name in its title bar. Settings is five pages behind one
    /// pane, and each is titled as the menu named it.
    private func title(of pane: WalletPane) -> String {
        switch pane {
        case .settings: return appState.settingsPage.title
        // The tile's own name: the pane has no tabs, so this is what
        // says which of the four is open.
        case .chat: return HomeTile.chatTitle(appState.chatMode)
        // Two tiles open this pane; the title says which list is showing.
        case .secrets: return appState.secretsShowTotp ? HomeTile.totpTitle : String(localized: "Secret")
        case .crypto: return String(localized: "Crypto tools")
        default: return pane.title
        }
    }

    /// The person menu — who am I living as, and every identity role I
    /// can switch to (Android's `personView`).
    ///
    /// Each of its rows that opens a form closes the menu first and
    /// leaves the form to ``afterPersonMenu``: two sheets cannot be on
    /// their way up and down at once.
    private func personMenu(for session: ActiveSession) -> some View {
        func then(_ open: @escaping () -> Void) {
            afterPersonMenu = open
            showPersonMenu = false
        }
        return PersonMenuView(session: session) {
            then { showAddWatched = true }
        } onSetMaster: {
            then { showSetMaster = true }
        } onAddServants: {
            then { showAddServants = true }
        } onCreateMultisig: {
            then { showCreateMultisig = true }
        } onAddMultisig: {
            then { showAddMultisig = true }
        } onSignMultisig: { fid in
            then { signingGroup = SigningGroup(fid: fid) }
        } onClose: {
            showPersonMenu = false
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    // MARK: - grid

    private static let columns = Array(repeating: GridItem(.flexible(), spacing: 8), count: 3)

    private func grid(for session: ActiveSession) -> some View {
        // A servant's prikey fetched from the chain makes the same identity
        // able to sign; nothing about `session` is observable, the revision is.
        _ = appState.identityRevision
        let canSign = session.canSign
        return LazyVGrid(columns: Self.columns, spacing: 8) {
            ForEach(HomeTile.all) { tile in
                let closedReason = tile.closedReason(canSign: canSign)
                // A shut pane counts nothing: the number would be an
                // invitation to open what cannot be opened.
                let count = closedReason == nil ? badges.count(for: tile) : 0
                Button {
                    if let closedReason {
                        identityNote = closedReason
                    } else {
                        open(tile)
                    }
                } label: {
                    VStack(spacing: 8) {
                        // The lock replaces the tile's own glyph rather
                        // than sitting beside it: the one fact worth
                        // reading here is that the pane is shut.
                        tileGlyph(closedReason == nil ? tile.icon : .system("lock"))
                            .frame(height: 32)
                            .overlay(alignment: .topTrailing) {
                                CountBadge(count: count)
                                    .offset(x: 16, y: -6)
                            }
                            .overlay(alignment: .bottomTrailing) {
                                if closedReason == nil, let state = status(of: tile) {
                                    TileStatusMark(state: state)
                                        .offset(x: 16, y: 6)
                                        // Ahead of the tile's own tap: a failed mark
                                        // asks to retry instead of opening the pane.
                                        .highPriorityGesture(TapGesture().onEnded {
                                            promptRetry(tile, state: state, session: session)
                                        }, including: state == .failed || state == .partial ? .all : .subviews)
                                }
                            }
                        Text(tile.title)
                            .font(.footnote)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                // Dimmed, not removed: a grid that reflows when you
                // switch identity reads as a bug.
                .foregroundStyle(closedReason == nil ? AnyShapeStyle(.primary) : AnyShapeStyle(.tertiary))
                .accessibilityHint(closedReason ?? "")
                // The tile keeps its name, for VoiceOver and for the UI
                // tests that find it by one; the count is its value.
                .accessibilityValue(count > 0 ? String(localized: "\(String(count)) new") : "")
            }
        }
    }

    @ViewBuilder
    private func tileGlyph(_ icon: HomeTile.Icon) -> some View {
        switch icon {
        case .system(let name):
            Image(systemName: name)
                .font(.system(size: 26))
        case .asset(let name):
            // Android's own drawing, a template tinted like the symbols.
            Image(name)
                .resizable()
                .scaledToFit()
                .frame(width: 32, height: 32)
        }
    }

    // MARK: - what is waiting

    /// DOCKs that stopped handing messages over until their balance is
    /// topped up. Above the grid rather than on a tile: it is the one
    /// thing here that stops the other counts from arriving at all.
    ///
    /// A paid top-up keeps its line, turned blue, until the server serves
    /// again: taking it away at Pay would read as fixed before anything
    /// was credited, and an orange "Top up" still showing would invite
    /// paying twice.
    /// The BASE this device could not connect to: the one failure that
    /// marks every server-backed tile, said once here. Opens the settings
    /// page holding this device's BASE.
    @ViewBuilder
    private var baseNotice: some View {
        if let base = appState.baseUnreachable {
            Button {
                appState.openSettings(.servers)
            } label: {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "icloud.slash")
                        .font(.title3)
                        .foregroundStyle(.orange)
                        .frame(width: 28)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(String(localized: "Can't reach \(base)")).font(.callout.weight(.semibold))
                        Text(String(localized: "The marked tiles can't load. Tap to choose servers."))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
                .contentShape(RoundedRectangle(cornerRadius: 12))
            }
            .buttonStyle(.plain)
        }
    }

    @ViewBuilder
    private var dockNotices: some View {
        ForEach(appState.unpaidDocks) { unpaid in
            let host = URLComponents(string: unpaid.dockUrl)?.host ?? unpaid.dockUrl
            let look: (title: String, symbol: String, tint: Color, detail: String) = {
                switch unpaid.stage() {
                case .needsPayment:
                    return (String(localized: "Top up \(host)"),
                            "creditcard.trianglebadge.exclamationmark", .orange,
                            String(localized: "\(unpaid.dockUrl) stopped handing over messages: \(unpaid.message). Click to top up your balance there."))
                case .confirming:
                    return (String(localized: "Top-up confirming: \(host)"),
                            "hourglass", .blue,
                            String(localized: "Paid. Messages from \(unpaid.dockUrl) resume once a block confirms the payment and the server credits it. Click for the txid."))
                case .lapsed:
                    return (String(localized: "Top-up not credited: \(host)"),
                            "exclamationmark.arrow.circlepath", .orange,
                            String(localized: "A top-up to \(unpaid.dockUrl) was sent over half an hour ago and the server still refuses. Click to check the txid or pay again."))
                }
            }()
            Button {
                toppingUp = unpaid
            } label: {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: look.symbol)
                        .font(.title3)
                        .foregroundStyle(look.tint)
                        .frame(width: 28)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(look.title).font(.callout.weight(.semibold))
                        Text(look.detail)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(look.tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
                .contentShape(RoundedRectangle(cornerRadius: 12))
            }
            .buttonStyle(.plain)
        }
    }

    private func reloadBadges(_ session: ActiveSession) {
        var now = HomeBadges()
        now.cash = SeenCashes.newCount(for: session)
        now.mail = (try? session.mails.unreadCount()) ?? 0
        // Our CID, so a group's `@` of it counts here before Chat is opened.
        appState.chatNames.resolve([session.liveFid], session: session)
        now.todo = TodoItem.count(in: session, myCid: appState.chatNames.cid(of: session.liveFid))
        for style in ChatModeStyle.all {
            now.unread[style.mode] = (try? session.conversations.unread(type: style.mode)) ?? 0
            // Invitations and agreements waiting on an answer are not
            // messages and raise no unread count; without them here one
            // that arrives in the background shows nowhere.
            now.awaiting[style.mode] = session.awaitingAnswer(type: style.mode)
        }
        appState.reloadFollowingUnread()
        now.following = appState.followingUnread
        if now != badges { badges = now }
    }

    /// The counts as the stores have them, then again once the servers
    /// have been asked. Nothing here reports a failure: the last known
    /// numbers stay, and the pane behind each tile says what went wrong.
    private func refresh(_ session: ActiveSession) async {
        reloadBadges(session)
        await reloadDockHealth(session)
        // Coins that arrived since the cache was written are what the
        // Cash badge counts, and what the card's balance is waiting for.
        await refreshCash(session)
        await appState.refreshLiveFidInfo()
        // Throttled in the session: one query a minute, however often
        // this screen comes back.
        await session.refreshTeamAnswers()
        reloadBadges(session)
    }

    // MARK: - server status marks

    /// Re-read every DOCK-backed tile's health from the registry.
    private func reloadDockHealth(_ session: ActiveSession) async {
        var now: [ImType: DockRegistry.Health] = [:]
        for style in ChatModeStyle.all {
            if let health = await session.dockRegistry.health(for: style.mode) {
                now[style.mode] = health
            }
        }
        if now != dockHealth { dockHealth = now }
    }

    /// Sync the cashes, keeping the Cash tile's mark in step. Waits for
    /// BASE: before it is connected the call could only fail.
    private func refreshCash(_ session: ActiveSession) async {
        guard appState.baseConnection != nil else {
            if cashSync == nil { cashSync = .loading }
            return
        }
        cashSync = .loading
        do {
            _ = try await session.wallet.refreshCashes(forFid: session.liveFid)
            cashSync = .ok
        } catch {
            cashSync = .failed
        }
        reloadBadges(session)
    }

    /// What the mark on `tile` says, or nil for a tile with no server behind it.
    private func status(of tile: HomeTile) -> DockRegistry.Health? {
        let baseDown = appState.baseUnreachable != nil
        switch tile.target {
        case .chat(let mode):
            return baseDown ? .failed : dockHealth[mode]
        case .pane(.cash):
            return baseDown ? .failed : (cashSync == .ok ? nil : cashSync)
        case .pane(.mail):
            // Cmail syncs when its pane opens; here only BASE is in question.
            return baseDown ? .failed : nil
        default:
            return nil
        }
    }

    private func promptRetry(_ tile: HomeTile, state: DockRegistry.Health, session: ActiveSession) {
        guard state == .failed || state == .partial else { return }
        Task {
            var reasons: [String] = []
            if let base = appState.baseUnreachable {
                reasons = [String(localized: "Can't reach the API server \(base).")]
            } else if case .chat(let mode) = tile.target {
                reasons = await session.dockRegistry.failureReasons(for: mode)
            } else if case .pane(.cash) = tile.target {
                reasons = [String(localized: "The cash sync did not reach the chain.")]
            }
            statusPrompt = StatusPrompt(
                target: tile.target,
                title: state == .partial
                    ? String(localized: "Some servers couldn't be reached")
                    : String(localized: "Couldn't reach the server"),
                detail: reasons.joined(separator: "\n")
            )
        }
    }

    private func retry(_ target: HomeTile.Target, _ session: ActiveSession) {
        if appState.baseUnreachable != nil {
            Task { await appState.reconnectBase() }
            return
        }
        switch target {
        case .chat(let mode):
            appState.retryDocks(for: mode)
        case .pane(.cash):
            Task { await refreshCash(session) }
        default:
            break
        }
    }

    private func open(_ tile: HomeTile) {
        switch tile.target {
        case .pane(.secrets):
            appState.openSecrets(totp: false)
        case .pane(let pane):
            appState.selectedPane = pane
        case .chat(let mode):
            // A team's count that is all offers is cleared by answering
            // them, not by looking at the list, so the tile goes where
            // the answering happens.
            if mode == .team, badges.unread[.team, default: 0] == 0, badges.awaiting[.team, default: 0] > 0 {
                appState.openTeamOffers()
            } else {
                appState.openChat(mode: mode)
            }
        case .totp:
            appState.openSecrets(totp: true)
        case .pay:
            appState.sendMode = .send
            appState.selectedPane = .send
        case .receive:
            showReceive = true
        }
    }

    // MARK: - panes

    @ViewBuilder
    private func detail(_ pane: WalletPane, for session: ActiveSession) -> some View {
        switch pane {
        case .overview:
            // The grid itself; never pushed.
            EmptyView()
        case .send:
            SendView(session: session)
        case .cash:
            CashView(session: session)
        case .transactions:
            TransactionsView(session: session)
        case .carve:
            CarveView(session: session)
        case .proofs:
            ProofsView(session: session)
        case .tokens:
            TokensView(session: session)
        case .contacts:
            ContactsView(session: session)
        case .todo:
            TodoView(session: session)
        case .chat:
            ChatView(session: session)
        case .mail:
            MailView(session: session)
        case .news:
            NewsView(session: session)
        case .helpBeginners:
            FirstFchBoardView(session: session)
        case .files:
            FilesView(session: session)
        case .secrets:
            SecretsView(session: session)
        case .publishText:
            PublishTextView(session: session)
        case .publishStatement:
            PublishStatementView(session: session)
        case .publishImage:
            PublishMediaView(session: session, kind: .image)
        case .publishSound:
            PublishMediaView(session: session, kind: .sound)
        case .publishVideo:
            PublishMediaView(session: session, kind: .video)
        case .protocols:
            ProtocolsView(session: session)
        case .services:
            ServicesView(session: session)
        case .codes:
            CodesView(session: session)
        case .apps:
            AppsView(session: session)
        case .crypto:
            ToolsView(session: session)
        case .convert:
            ConvertView(session: session)
        case .logs:
            SystemMessagesView(session: session)
        case .settings:
            SettingsView(session: session, page: appState.settingsPage)
        }
    }

    @ViewBuilder
    private var identityNoteBanner: some View {
        if let identityNote {
            HStack(spacing: 8) {
                Image(systemName: "info.circle")
                CopyableText(identityNote, font: .callout)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button {
                    self.identityNote = nil
                } label: {
                    Image(systemName: "xmark.circle.fill")
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(.regularMaterial)
        }
    }
}

// MARK: - badges

/// What is waiting behind the tiles that can have something waiting.
struct HomeBadges: Equatable {
    /// Cashes the Cash pane has not shown yet.
    var cash = 0
    var mail = 0
    /// Everything on the Todo page.
    var todo = 0
    var unread: [ImType: Int] = [:]
    /// Invitations and agreements that want an answer.
    var awaiting: [ImType: Int] = [:]
    /// Unread records from followed contacts, per Publish kind — the
    /// Following tab of each Publish pane.
    var following: [FollowedKind: Int] = [:]

    func count(for tile: HomeTile) -> Int {
        switch tile.target {
        case .pane(let pane) where pane.followedKind != nil:
            return following[pane.followedKind!, default: 0]
        case .pane(.cash): return cash
        case .pane(.mail): return mail
        case .pane(.todo): return todo
        case .chat(let mode): return unread[mode, default: 0] + awaiting[mode, default: 0]
        case .pane, .pay, .receive, .totp: return 0
        }
    }
}

/// A tapped failed mark, waiting for Retry or Cancel.
struct StatusPrompt {
    let target: HomeTile.Target
    let title: String
    let detail: String
}

/// The bottom corner of a server-backed tile: a spinner until its server
/// first answers, a struck-through cloud when it could not be reached —
/// red when nothing behind the tile answered, orange when part of it did.
/// Android's `TileStatusMark`. Nothing once all is well.
struct TileStatusMark: View {
    let state: DockRegistry.Health

    var body: some View {
        switch state {
        case .loading:
            ProgressView()
                .controlSize(.mini)
                .frame(width: 18, height: 18)
                .background(Circle().fill(.background))
                .accessibilityLabel(String(localized: "Waiting for the server"))
        case .failed, .partial:
            Image(systemName: "icloud.slash")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(state == .partial ? Color.orange : Color.red)
                .frame(width: 18, height: 18)
                .background(Circle().fill(.background))
                .overlay(Circle().stroke(.separator, lineWidth: 0.5))
                .contentShape(Circle())
                .accessibilityLabel(state == .partial
                    ? String(localized: "Some servers couldn't be reached")
                    : String(localized: "Couldn't reach the server"))
                .accessibilityAddTraits(.isButton)
        case .ok:
            EmptyView()
        }
    }
}

/// Android's red count on a tile's corner. Nothing at zero.
struct CountBadge: View {
    let count: Int

    var body: some View {
        if count > 0 {
            Text(verbatim: count > 99 ? "99+" : String(count))
                .font(.caption2.weight(.bold))
                .monospacedDigit()
                .foregroundStyle(.white)
                .padding(.horizontal, 5)
                .frame(minWidth: 18, minHeight: 18)
                .background(Color.red, in: Capsule())
                .fixedSize()
                .accessibilityHidden(true)
        }
    }
}

// MARK: - tiles

/// One square of the home grid.
///
/// **The order is Android's**, row for row, so someone who knows where
/// Cmail is on their phone finds it in the same place here. Android's
/// `GridLayout` places each tile by row and column, so its file order is
/// not its screen order: follow the `layout_row`/`layout_column`
/// attributes. Carve has no tile (it is in Pay); TOTP is in the Tools pane, as in
/// Android's Tools menu; Logs and First FCH are in the settings menu,
/// where Android has them.
struct HomeTile: Identifiable {
    enum Target {
        case pane(WalletPane)
        /// The Chat pane, on one of its four tabs. Android gives each
        /// its own tile.
        case chat(ImType)
        /// The Send pane, on its plain Send tab.
        case pay
        /// The live FID as a QR code.
        case receive
        /// The Secret pane, on its TOTP codes: Android's TOTP screen.
        case totp
    }

    /// What the tile shows above its name: an SF Symbol, or one of
    /// Android's drawings in `Assets.xcassets/HomeTiles` where no symbol
    /// looks like it.
    enum Icon {
        case system(String)
        case asset(String)

        var key: String {
            switch self {
            case .system(let name), .asset(let name): return name
            }
        }
    }

    let title: String
    let icon: Icon
    let target: Target

    /// The image is what tells tiles apart: titles change with the language.
    var id: String { icon.key + "|" + title }

    /// Why this tile cannot be opened by the live identity, if it cannot.
    func closedReason(canSign: Bool) -> String? {
        guard !canSign else { return nil }
        switch target {
        case .pane(let pane): return pane.needsKey ? pane.closedReason : nil
        case .chat: return WalletPane.chat.closedReason
        case .totp: return WalletPane.secrets.closedReason
        case .pay, .receive: return nil
        }
    }

    private static func pane(_ pane: WalletPane, _ title: String? = nil, asset: String? = nil) -> HomeTile {
        HomeTile(title: title ?? pane.title,
                 icon: asset.map(Icon.asset) ?? .system(pane.systemImage),
                 target: .pane(pane))
    }

    private static func chat(_ mode: ImType, _ title: String, asset: String) -> HomeTile {
        HomeTile(title: title, icon: .asset(asset), target: .chat(mode))
    }

    /// The name of the tile that opens Chat on `mode`.
    static func chatTitle(_ mode: ImType) -> String {
        for tile in all {
            if case .chat(mode) = tile.target { return tile.title }
        }
        return WalletPane.chat.title
    }

    static let totpTitle = String(localized: "TOTP")

    /// Three to a row, in the rows and columns Android's `activity_home`
    /// grid places them: Sound, Statement and Disk as the fourth row,
    /// Text, Image and Video under them. Carve is a button in Pay.
    static let all: [HomeTile] = [
        pane(.news), pane(.convert, String(localized: "Convert")), pane(.crypto, String(localized: "Tools")),
        pane(.protocols, String(localized: "Protocol")), pane(.services, String(localized: "Service")), pane(.codes),
        pane(.proofs, String(localized: "Proof")), pane(.tokens, String(localized: "Token"), asset: "tile.chip"),
        pane(.apps, String(localized: "APP"), asset: "tile.app"),
        pane(.publishSound), pane(.publishStatement), pane(.files),
        pane(.publishText), pane(.publishImage), pane(.publishVideo),
        pane(.todo), pane(.secrets, String(localized: "Secret")), pane(.cash),
        pane(.transactions, String(localized: "TX"), asset: "tile.tx"),
        HomeTile(title: String(localized: "Receive"), icon: .asset("tile.receive"), target: .receive),
        HomeTile(title: String(localized: "Pay"), icon: .system("paperplane"), target: .pay),
        chat(.square, String(localized: "Square"), asset: "tile.group"),
        chat(.team, String(localized: "Team"), asset: "tile.team"),
        chat(.room, String(localized: "Room"), asset: "tile.room"),
        pane(.contacts, String(localized: "Contact"), asset: "tile.contact"), pane(.mail),
        HomeTile(title: String(localized: "Talk"), icon: .system("bubble.left.and.bubble.right"), target: .chat(.p2p)),
    ]
}
