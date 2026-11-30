import SwiftUI
import FCCore
import FCDomain
import FCUI

/// Carve: write any text into the chain — Android's `CarveActivity`.
///
/// The text goes into the transaction's OP_RETURN, public and permanent.
/// Ticking "Also pay" adds payees, each its own output of the same
/// transaction, as Android's checkbox does. Coins are chosen for you;
/// the Compose form (Send → Advanced) is there for choosing them by hand.
///
/// A watch-only identity builds the same transaction unsigned, to be
/// signed where the key lives. The history (Android's OpReturn screen)
/// lists everything this FID has carved, read from the chain's index.
struct CarveView: View {
    @Environment(AppState.self) private var appState
    let session: ActiveSession

    @State private var text = ""
    @State private var paying = false
    @State private var payments: [TextCarve.Payment] = []
    @State private var payeeFid = ""
    @State private var payeeAmount = "0.001"

    @State private var busy = false
    @State private var status: (text: String, isError: Bool)?
    @State private var txid: String?
    @State private var unsigned: WalletService.UnsignedSendResult?

    @State private var showHistory = false
    @State private var showScan = false
    @State private var pick: FidPickerRequest?
    @FocusState private var editing: Bool

    private var bytes: Int { Data(text.utf8).count }

    private var canCarve: Bool {
        !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && bytes <= TextCarve.maxBytes
            && !busy
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            PaneHeader(session: session)
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    textSection
                    Toggle("Also pay", isOn: $paying.animation())
                        .onChange(of: paying) { _, on in
                            // Android clears the payees when the box is
                            // unticked: what is hidden is not paid.
                            if !on { payments = [] }
                        }
                    if paying { paymentsSection }
                    if let status {
                        CopyableText(status.text, font: .callout)
                            .foregroundStyle(status.isError ? .red : .green)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if let txid { resultRow(txid) }
                }
                .padding(.bottom, 12)
            }
            .scrollDismissesKeyboard(.interactively)
        }
        .padding(.horizontal)
        .bottomBar { actions }
        .sheet(isPresented: $showHistory) {
            CarveHistorySheet(session: session) { showHistory = false }
        }
        .sheet(item: Binding(
            get: { unsigned.map(UnsignedBox.init) },
            set: { if $0 == nil { unsigned = nil } }
        )) { box in
            UnsignedTxSheet(result: box.result) { unsigned = nil }
        }
        .sheet(isPresented: $showScan) {
            QrScanSheet(title: String(localized: "Scan payee FID")) { scanned in
                payeeFid = scanned
                showScan = false
            } onCancel: { showScan = false }
        }
        .sheet(item: $pick) { request in
            FidPickerSheet(session: session, request: request) { picked in
                pick = nil
                handlePicked(picked.map(\.fid))
            } onCancel: { pick = nil }
        }
    }

    // MARK: - sections

    private var textSection: some View {
        LabeledField(
            String(localized: "Text to carve"),
            hint: String(localized: "\(String(bytes)) of \(String(TextCarve.maxBytes)) bytes. Public and permanent: anyone can read it, and nobody can remove it.")
        ) {
            TextField("", text: $text, prompt: Text("The text carved on chain"), axis: .vertical)
                .lineLimit(4...12)
                .fieldInputStyle()
                .focused($editing)
        }
        .foregroundStyle(bytes > TextCarve.maxBytes ? .red : .primary)
    }

    private var paymentsSection: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 8) {
                if payments.isEmpty {
                    Text("Nobody added yet.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(Array(payments.enumerated()), id: \.offset) { index, payment in
                        HStack(spacing: 10) {
                            CopyableText(
                                display: payment.fid.elidingMiddle(head: 10, tail: 8),
                                copy: payment.fid,
                                font: .system(.caption, design: .monospaced)
                            )
                            Spacer(minLength: 8)
                            Text(coins(payment.amount)).font(.body.monospacedDigit())
                            Button(role: .destructive) {
                                payments.remove(at: index)
                            } label: {
                                Image(systemName: "minus.circle")
                            }
                            .buttonStyle(.borderless)
                            .accessibilityLabel(Text("Remove"))
                        }
                        Divider()
                    }
                }

                HStack(spacing: 8) {
                    TextField("", text: $payeeFid, prompt: Text("Pay to  F… or 3…"))
                        .font(.system(.body, design: .monospaced))
                        .fieldInputStyle()
                    Button {
                        pick = .many(
                            title: String(localized: "Who is this paying?"),
                            subtitle: String(localized: "Pick one to fill the field, or several to pay them all the same amount."),
                            initialQuery: payeeFid.trimmed
                        )
                    } label: {
                        Image(systemName: "person.text.rectangle")
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel(Text("Choose payees"))
                    Button { showScan = true } label: { Image(systemName: "qrcode.viewfinder") }
                        .buttonStyle(.borderless)
                        .accessibilityLabel(Text("Scan payee FID"))
                }
                HStack(spacing: 8) {
                    TextField("", text: $payeeAmount, prompt: Text("0.001"))
                        .keyboardType(.decimalPad)
                        .fieldInputStyle()
                        .frame(width: 120)
                    Text("F").foregroundStyle(.secondary)
                    Spacer()
                    Button {
                        addPayment()
                    } label: {
                        Label("Add", systemImage: "plus.circle.fill")
                    }
                    .buttonStyle(.borderless)
                    .disabled(payeeFid.trimmed.isEmpty)
                }
            }
            .padding(6)
        }
    }

    private func resultRow(_ txid: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                Text("Carved").bold()
            }
            CopyableText(
                display: "txid: \(txid)",
                copy: txid,
                font: .system(.caption, design: .monospaced)
            )
            .lineLimit(1)
            .truncationMode(.middle)
            Text("It joins the history once a block confirms it.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    // MARK: - bar

    @ViewBuilder
    private var actions: some View {
        Button {
            clear()
        } label: {
            Label("Clear", systemImage: "trash")
        }
        .disabled(text.isEmpty && payments.isEmpty && !paying)

        Button {
            showHistory = true
        } label: {
            Label("History", systemImage: "clock.arrow.circlepath")
        }

        Button {
            copyDocument()
        } label: {
            Label("Copy JSON", systemImage: "doc.on.doc")
        }
        .disabled(text.isEmpty && payments.isEmpty)

        Button {
            Task { await carve() }
        } label: {
            Label(
                busy ? String(localized: "Carving…")
                    : session.canSign ? String(localized: "Carve") : String(localized: "Build unsigned"),
                systemImage: session.canSign ? "hammer" : "doc.badge.gearshape",
                busy: busy
            )
        }
        .disabled(!canCarve)
    }

    // MARK: - actions

    private func clear() {
        text = ""
        payments = []
        payeeFid = ""
        payeeAmount = "0.001"
        paying = false
        status = nil
        txid = nil
        editing = false
    }

    private var payeeAmountSats: Int64? {
        guard let value = Double(payeeAmount.trimmed),
              value >= TxFee.minAmountCoins, value <= TxFee.maxAmountCoins
        else { return nil }
        return Int64((value * Double(Cash.satoshisPerBch)).rounded())
    }

    private func addPayment() {
        let fid = payeeFid.trimmed
        guard (try? FchAddress(fid: fid, expectedVersionByte: nil)) != nil else {
            status = (String(localized: "\(fid) is not a valid FCH address."), true)
            return
        }
        guard let amount = payeeAmountSats else {
            status = (String(localized: "Amount must be between \(String(TxFee.minAmountCoins)) and \(String(Int(TxFee.maxAmountCoins))) F."), true)
            return
        }
        payments.append(.init(fid: fid, amount: amount))
        payeeFid = ""
        status = nil
    }

    /// One pick fills the field; several are each paid the amount typed,
    /// as Android's batch dialog does.
    private func handlePicked(_ fids: [String]) {
        guard !fids.isEmpty else { return }
        if fids.count == 1 {
            payeeFid = fids[0]
            return
        }
        guard let amount = payeeAmountSats else {
            status = (String(localized: "Enter an amount first, then pick several to pay each of them that much."), true)
            return
        }
        payments.append(contentsOf: fids.map { .init(fid: $0, amount: amount) })
        status = (String(localized: "Added \(String(fids.count)) output(s)."), false)
    }

    private func copyDocument() {
        do {
            let json = try TextCarve.document(sender: session.liveFid, text: text, payments: payments).exportJson()
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(json, forType: .string)
            status = (String(localized: "Transaction JSON copied."), false)
        } catch {
            status = (String(describing: error), true)
        }
    }

    @MainActor
    private func carve() async {
        editing = false
        busy = true
        status = nil
        txid = nil
        defer { busy = false }
        do {
            if session.canSign {
                let result = try await session.carveTextFromLive(text, payments: payments)
                txid = result.remoteTxid
                text = ""
                payments = []
                paying = false
                await appState.refreshLiveFidInfo()
            } else {
                unsigned = try await session.unsignedTextCarveFromLive(text, payments: payments)
            }
        } catch {
            status = (String(describing: error), true)
        }
    }

    private func coins(_ sats: Int64) -> String {
        let f = NumberFormatter()
        f.minimumFractionDigits = 0
        f.maximumFractionDigits = 8
        f.usesGroupingSeparator = false
        return (f.string(from: NSNumber(value: Double(sats) / Double(Cash.satoshisPerBch))) ?? "0") + " F"
    }
}

/// `.sheet(item:)` needs something Identifiable.
private struct UnsignedBox: Identifiable {
    let id = UUID()
    let result: WalletService.UnsignedSendResult
}

/// Everything this FID has carved, newest first — Android's
/// `OpReturnActivity`.
struct CarveHistorySheet: View {
    let session: ActiveSession
    let onClose: () -> Void

    @State private var records: [OpReturnRecord] = []
    @State private var last: [String]?
    @State private var total: Int64?
    @State private var loading = false
    @State private var error: String?
    @State private var reachedEnd = false

    var body: some View {
        NavigationStack {
            List {
                if let error {
                    CopyableText(error, font: .callout).foregroundStyle(.red)
                }
                if records.isEmpty && !loading && error == nil {
                    Text("Nothing carved from this FID yet.")
                        .foregroundStyle(.secondary)
                }
                ForEach(records) { record in
                    row(record)
                }
                if !records.isEmpty && !reachedEnd {
                    HStack {
                        Spacer()
                        if loading {
                            ProgressView()
                        } else {
                            Button("Load more") { Task { await load(more: true) } }
                                .buttonStyle(.borderless)
                        }
                        Spacer()
                    }
                }
            }
            .listStyle(.plain)
            .navigationTitle(total.map { String(localized: "Carved (\(String($0)))") } ?? String(localized: "Carved"))
            .navigationBarTitleDisplayMode(.inline)
            .overlay { if loading && records.isEmpty { ProgressView() } }
        }
        .sheetFrame(width: 560, height: 720)
        .bottomBar(back: onClose) {
            Button {
                Task { await load(more: false) }
            } label: {
                Label("Refresh", systemImage: "arrow.clockwise")
            }
            .disabled(loading)
        }
        .task { await load(more: false) }
    }

    private func row(_ record: OpReturnRecord) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            CopyableText(record.opReturn ?? "", font: .body)
                .lineLimit(8)
            HStack(spacing: 8) {
                if let time = record.time {
                    Text(Date(timeIntervalSince1970: TimeInterval(time)), format: .dateTime.year().month().day().hour().minute())
                }
                if let height = record.height {
                    Text("#\(String(height))").monospacedDigit()
                }
                if let paid = record.paid, paid > 0 {
                    Text("paid \(String(format: "%.8g", Double(paid) / Double(Cash.satoshisPerBch))) F")
                }
                Spacer(minLength: 0)
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            CopyableText(
                display: record.id.elidingMiddle(head: 10, tail: 10),
                copy: record.id,
                font: .caption2.monospaced()
            )
            .foregroundStyle(.secondary)
        }
        .padding(.vertical, 4)
    }

    @MainActor
    private func load(more: Bool) async {
        guard !loading else { return }
        loading = true
        defer { loading = false }
        do {
            let page = try await session.opReturnService.fetch(
                signer: session.liveFid, after: more ? last : nil
            )
            records = more ? records + page.records : page.records
            last = page.last
            total = page.total
            reachedEnd = page.records.isEmpty || page.last == nil
                || (page.total.map { Int64(records.count) >= $0 } ?? false)
            error = nil
        } catch {
            self.error = String(describing: error)
        }
    }
}

private extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}
