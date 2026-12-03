import SwiftUI
import FCUI

/// Android's search and sort rows (`activity_record_list.xml`), for the
/// list panes: they sit at the bottom, above the tabs, as on Android.
///
/// **Search row**: the box filters the rows loaded here as you type; on
/// a chain tab the field menu says which field the chain search looks
/// in, and the magnifier at the box's right end (or Return) searches
/// the whole index.
struct SearchRow<F: Hashable>: View {
    let prompt: String
    @Binding var text: String
    @Binding var field: F?
    let fields: [F]
    let label: (F) -> String
    /// False on a tab kept on this device: there is no index to search.
    var chain: Bool = true
    var onSearch: () -> Void = {}

    var body: some View {
        HStack(spacing: 6) {
            if chain && !fields.isEmpty {
                Menu {
                    Picker("Search in", selection: $field) {
                        Text("All fields").tag(F?.none)
                        ForEach(fields, id: \.self) { Text(label($0)).tag(F?.some($0)) }
                    }
                } label: {
                    HStack(spacing: 2) {
                        Text(field.map(label) ?? String(localized: "All fields"))
                            .lineLimit(1)
                        Image(systemName: "chevron.down").font(.caption2)
                    }
                    .font(.subheadline)
                    .fixedSize()
                }
                .accessibilityLabel(Text("Search in"))
            }
            // The magnifier at the box's right end searches the chain.
            SearchField(prompt, text: $text, minWidth: 60, maxWidth: .infinity,
                        onSearch: chain ? { if !text.trimmingCharacters(in: .whitespaces).isEmpty { onSearch() } } : nil)
                .onSubmit { if chain { onSearch() } }
        }
    }
}

extension SearchRow where F == Never {
    /// A list with no chain behind it: the box alone.
    init(prompt: String, text: Binding<String>) {
        self.init(prompt: prompt, text: text, field: .constant(nil), fields: [], label: { _ in "" }, chain: false)
    }
}

/// **Sort chips**: the list's own order first, then one chip per field.
/// Tapping the chosen chip flips its direction (↓ ↑); the own-order chip
/// has none. A new field starts A→Z when it is a name, newest first
/// otherwise — Android's `ascendingFirst`.
struct SortChips<F: Hashable>: View {
    @Binding var field: F?
    @Binding var ascending: Bool
    let fields: [F]
    let label: (F) -> String
    /// The list's own order; nil when every order is a field (Cash).
    let defaultLabel: String?
    /// Kept for the callers written for ``SortMenu``; the own-order chip
    /// never shows a direction, so it is not needed here.
    var orderApplies = true

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                if let defaultLabel {
                    chip(defaultLabel, on: field == nil) {
                        field = nil
                        ascending = false
                    }
                }
                ForEach(fields, id: \.self) { f in
                    let on = field == f
                    chip(label(f) + (on ? (ascending ? " ↑" : " ↓") : ""), on: on) {
                        if on {
                            ascending.toggle()
                        } else {
                            ascending = Self.ascendingFirst(f)
                            field = f
                        }
                    }
                }
            }
            .padding(.vertical, 1)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text("Sort by"))
    }

    private func chip(_ title: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.footnote.weight(on ? .semibold : .regular))
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .foregroundStyle(on ? Color.accentColor : Color.secondary)
                .overlay(Capsule().stroke(on ? Color.accentColor : Color.secondary.opacity(0.4), lineWidth: 1))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    /// Names, titles, people and types read A→Z first; heights, times,
    /// sizes and amounts newest or largest first.
    static func ascendingFirst(_ f: F) -> Bool {
        let name = String(describing: f).lowercased()
        return ["name", "title", "owner", "publisher", "issuer", "type", "sender", "recipient", "fid", "deployer", "doer", "act"]
            .contains { name.contains($0) }
    }
}
