import SwiftUI
import FCDomain
import FCUI

/// A whole transaction: its figures, its OP_RETURN, and every input and
/// output, whoever owns them. Clicking one opens that cash, and a cash
/// links to the transactions that created and spent it, each a page of
/// its own, so coins can be followed along the chain.
struct TxDetailSheet: View {

    /// What a row hands over. `group` is the live FID's side of the
    /// transaction, shown when the server can't give the whole of it.
    struct Target: Identifiable {
        let txid: String
        var group: TxGroup? = nil
        var id: String { txid }
    }

    let session: ActiveSession
    let target: Target
    let onClose: () -> Void

    private enum Page: Hashable {
        case tx(String)
        case cash(CashMask)
    }

    @State private var path: [Page] = []

    var body: some View {
        NavigationStack(path: $path) {
            page(.tx(target.txid))
                .navigationDestination(for: Page.self) { page($0) }
        }
        .sheetFrame(width: 640, height: 620)
        .fidDetailsHost(session: session)
    }

    @ViewBuilder
    private func page(_ page: Page) -> some View {
        Group {
            switch page {
            case .tx(let txid):
                TxPage(
                    session: session, txid: txid,
                    group: txid == target.txid ? target.group : nil,
                    openCash: { path.append(.cash($0)) }
                )
                .navigationTitle("Transaction")
            case .cash(let mask):
                CashPage(
                    session: session, mask: mask, known: knownCash(mask.id),
                    openTx: { path.append(.tx($0)) }
                )
                .navigationTitle("Cash")
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        // Back goes one page; Close leaves however deep the trail is.
        .bottomBar(back: { if path.isEmpty { onClose() } else { path.removeLast() } }) {
            if !path.isEmpty {
                Button(action: onClose) { Label("Close", systemImage: "xmark") }
            }
        }
    }

    private func knownCash(_ id: String) -> Cash? {
        guard let group = target.group else { return nil }
        return (group.incoming + group.outgoing).first { $0.cashId == id }
    }
}

// MARK: - transaction

private struct TxPage: View {
    let session: ActiveSession
    let txid: String
    let group: TxGroup?
    let openCash: (CashMask) -> Void

    @State private var tx: TxRecord?
    @State private var opReturn: String?
    @State private var showAllText = false
    @State private var loading = true
    @State private var loadError: String?

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 10) {
                DetailLine("Txid") { IdText(txid) }
                if let tx {
                    summary(tx)
                    if let text = opReturn ?? tx.opReBrief, !text.isEmpty {
                        Divider()
                        Text(verbatim: "OP_RETURN").font(.headline)
                        // Folded, or a long carve puts the inputs and
                        // outputs screens away. A tap copies all of it.
                        CopyableText(text, font: .caption.monospaced())
                            .lineLimit(showAllText ? nil : 5)
                            .fixedSize(horizontal: false, vertical: true)
                        if text.count > 200 {
                            Button(showAllText ? "Show less" : "Show all") { showAllText.toggle() }
                                .buttonStyle(.borderless)
                                .font(.callout)
                        }
                    }
                    if tx.isCoinbase {
                        Divider()
                        Text("Newly mined coins — this transaction has no inputs.")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    } else {
                        list("Inputs", tx.spentCashes ?? [], count: tx.inCount)
                    }
                    list("Outputs", tx.issuedCashes ?? [], count: tx.outCount)
                } else if loading {
                    ProgressView().frame(maxWidth: .infinity).padding(30)
                } else {
                    unavailable
                }
            }
            .padding(16)
        }
        .task { await load() }
    }

    @ViewBuilder
    private func summary(_ tx: TxRecord) -> some View {
        if let t = tx.blockTime { DetailLine("Time") { DateStampText(seconds: t) } }
        if let h = tx.height { DetailLine("Block height") { CopyableText(String(h)) } }
        if let v = tx.inValueT, !tx.isCoinbase { DetailLine("Total in") { Text(DetailFormat.fch(v)) } }
        if let v = tx.outValueT { DetailLine("Total out") { Text(DetailFormat.fch(v)) } }
        if let v = tx.fee { DetailLine("Fee") { Text(DetailFormat.fch(v)) } }
        if let v = tx.cdd {
            DetailLine("CoinDays destroyed") { Text("\(CoinDayCashPicker.grouped(v)) CD") }
        }
        if let v = tx.lockTime, v > 0 { DetailLine("Lock time") { CopyableText(String(v)) } }
    }

    @ViewBuilder
    private func list(_ title: LocalizedStringKey, _ cashes: [CashMask], count: Int?) -> some View {
        Divider()
        HStack(spacing: 6) {
            Text(title).font(.headline)
            Text(verbatim: String(count ?? cashes.count)).foregroundStyle(.secondary)
        }
        ForEach(cashes, id: \.id) { mask in
            CashMaskRow(mask: mask, isMine: mask.owner == session.liveFid) { openCash(mask) }
        }
    }

    /// The server has no such transaction, or couldn't be asked. What
    /// the wallet knows of it — our own cashes — still shows.
    @ViewBuilder
    private var unavailable: some View {
        if let loadError {
            CopyableText(loadError, font: .callout, color: .red)
                .fixedSize(horizontal: false, vertical: true)
        } else {
            Text("The server doesn't have this transaction yet. Its full details appear once it is in a block.")
                .font(.callout)
                .foregroundStyle(.orange)
                .fixedSize(horizontal: false, vertical: true)
        }
        Button("Try again") { Task { await load() } }
        if let group {
            Text("Only this identity's cashes are shown.")
                .font(.caption)
                .foregroundStyle(.secondary)
            if !group.outgoing.isEmpty { list("Inputs", masks(group.outgoing), count: nil) }
            if !group.incoming.isEmpty { list("Outputs", masks(group.incoming), count: nil) }
        }
    }

    private func masks(_ cashes: [Cash]) -> [CashMask] {
        cashes.compactMap { cash in
            cash.cashId.map { CashMask(id: $0, owner: cash.owner, value: cash.value, cdd: cash.cdd) }
        }
    }

    private func load() async {
        loading = true
        loadError = nil
        defer { loading = false }
        do {
            tx = try await session.wallet.fetchTx(id: txid)
        } catch is CancellationError {
            return
        } catch {
            loadError = String(describing: error)
            return
        }
        // The record holds only the first bytes; they stand if the
        // whole text can't be read.
        if tx?.opReBrief?.isEmpty == false {
            opReturn = try? await session.wallet.fetchOpReturn(txid: txid)
        }
    }
}

private struct CashMaskRow: View {
    let mask: CashMask
    let isMine: Bool
    let open: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            if mask.isOpReturn {
                Image(systemName: "text.alignleft").frame(width: 28, height: 28)
                Text(verbatim: "OP_RETURN").font(.callout)
            } else {
                TxFidLine(fid: mask.owner ?? "", isMine: isMine)
            }
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 2) {
                Text(DetailFormat.fch(mask.value ?? 0)).font(.callout.monospacedDigit())
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                if let cdd = mask.cdd {
                    Text("\(CoinDayCashPicker.grouped(cdd)) CD")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
            Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.tertiary)
        }
        .padding(.vertical, 4)
        .padding(.horizontal, 8)
        .background(isMine ? Color.accentColor.opacity(0.10) : .clear)
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .contentShape(Rectangle())
        .onTapGesture(perform: open)
        .help("Show this cash")
        .accessibilityIdentifier("tx.cash")
    }
}

// MARK: - cash

private struct CashPage: View {
    let session: ActiveSession
    let mask: CashMask
    let known: Cash?
    let openTx: (String) -> Void

    @State private var fetched: Cash?
    @State private var loading = true
    @State private var loadError: String?

    private var cash: Cash? { fetched ?? known }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                DetailLine("Amount") { Text(DetailFormat.fch(cash?.value ?? mask.value ?? 0)) }
                if let owner = cash?.owner ?? mask.owner, !mask.isOpReturn {
                    DetailLine("Owner") { TxFidLine(fid: owner, isMine: owner == session.liveFid) }
                }
                DetailLine("Cash ID") { IdText(mask.id) }
                if let cash { details(cash) }
                if loading {
                    ProgressView().controlSize(.small)
                } else if let loadError {
                    CopyableText(loadError, font: .callout, color: .red)
                        .fixedSize(horizontal: false, vertical: true)
                    Button("Try again") { Task { await load() } }
                } else if fetched == nil {
                    Text("The server doesn't have this cash yet.")
                        .font(.callout)
                        .foregroundStyle(.orange)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
        }
        .task { await load() }
    }

    @ViewBuilder
    private func details(_ cash: Cash) -> some View {
        let spent = cash.valid == false
        if !mask.isOpReturn {
            DetailLine("Status") {
                Text(spent ? "Spent" : "Unspent").foregroundStyle(spent ? .orange : .green)
            }
            if spent, let cdd = cash.cdd {
                DetailLine("CoinDays destroyed") { Text("\(CoinDayCashPicker.grouped(cdd)) CD") }
            } else if !spent, let cd = cash.cd {
                DetailLine("CoinDays") { Text("\(CoinDayCashPicker.grouped(cd)) CD") }
            }
        }
        if let type = cash.type { DetailLine("Type") { CopyableText(type) } }
        if let lock = cash.lockTime, lock > 0 { DetailLine("Lock time") { CopyableText(String(lock)) } }
        if let script = cash.lockScript, !script.isEmpty {
            DetailLine("Lock script") { IdText(script) }
        }
        Divider()
        txLink("Created by", cash.birthTxId, index: cash.birthIndex, height: cash.birthHeight, time: cash.birthTime)
        if spent, let txid = cash.spendTxId {
            txLink("Spent by", txid, index: cash.spendIndex, height: cash.spendHeight, time: cash.spendTime)
        }
    }

    private func txLink(
        _ title: LocalizedStringKey, _ txid: String, index: Int?, height: Int64?, time: Int64?
    ) -> some View {
        DetailLine(title) {
            VStack(alignment: .leading, spacing: 4) {
                IdText(txid)
                HStack(spacing: 10) {
                    if let index { Text("Index \(String(index))") }
                    if let height { Text("Block \(String(height))") }
                    if let time { DateStampText(seconds: time) }
                }
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                Button("Open transaction") { openTx(txid) }
                    .buttonStyle(.borderless)
            }
        }
    }

    private func load() async {
        loading = true
        loadError = nil
        defer { loading = false }
        do {
            fetched = try await session.wallet.fetchCash(id: mask.id)
        } catch is CancellationError {
            return
        } catch {
            loadError = String(describing: error)
        }
    }
}

// MARK: - pieces

private struct DetailLine<Content: View>: View {
    let title: LocalizedStringKey
    let content: Content

    init(_ title: LocalizedStringKey, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(title)
                .foregroundStyle(.secondary)
                .frame(width: 104, alignment: .leading)
            content
            Spacer(minLength: 0)
        }
        .font(.callout)
    }
}

private struct IdText: View {
    let value: String
    init(_ value: String) { self.value = value }

    var body: some View {
        CopyableText.elidingMiddle(value, head: 10, tail: 10, font: .callout.monospaced())
            .lineLimit(1)
    }
}

/// Its own view so that it reads the sheet's `inspectFid`, not the
/// window's behind it.
private struct TxFidLine: View {
    let fid: String
    let isMine: Bool
    @Environment(\.inspectFid) private var inspectFid

    var body: some View {
        HStack(spacing: 8) {
            Button { inspectFid(fid) } label: { FidAvatarView(fid: fid, size: 28) }
                .buttonStyle(.plain)
                .disabled(fid.isEmpty)
                .help("Show this FID's details, standing and ratings")
            CopyableText.elidingMiddle(fid, head: 6, tail: 6, font: .callout.monospaced())
                .lineLimit(1)
                // Smaller rather than cut: an id must keep its tail.
                .minimumScaleFactor(0.6)
            if isMine {
                Text("You").font(.caption.bold()).foregroundStyle(Color.accentColor)
            } else {
                ContactLabelText(fid: fid)
            }
        }
    }
}

private enum DetailFormat {
    static func fch(_ sats: Int64) -> String { CoinDayCashPicker.coins(sats) + " FCH" }
}
