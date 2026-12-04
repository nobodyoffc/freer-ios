import SwiftUI

/// Android's tab panel (`activity_record_list.xml`, `record_panel`): a
/// list's rows, search and sorts sit in one softly tinted panel, and the
/// selected tab below it is filled in the same tint with a rounded
/// bottom, so it hangs from the panel. Switching tabs moves that join at
/// once — no slide, no press highlight. A thin line separates the rows
/// from the search and sort controls.
///
///     TabPanel {
///         list
///         Spacer(minLength: 0)
///     } controls: {
///         toolbar
///     } tabs: {
///         PanelTabs("Tab", selection: $tab)
///     }
struct TabPanel<Content: View, Controls: View, Tabs: View>: View {
    @ViewBuilder let content: Content
    @ViewBuilder let controls: Controls
    @ViewBuilder let tabs: Tabs

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 10) {
                content
                if Controls.self != EmptyView.self {
                    Divider()
                }
                controls
            }
            .padding(.horizontal, 8)
            .padding(.top, 8)
            .padding(.bottom, 10)
            .background(
                UnevenRoundedRectangle(topLeadingRadius: TabPanelStyle.radius,
                                       topTrailingRadius: TabPanelStyle.radius,
                                       style: .continuous)
                    .fill(TabPanelStyle.fill)
            )
            tabs
        }
    }
}

extension TabPanel where Controls == EmptyView {
    /// A panel with no search or sort controls (TX): no dividing line.
    init(@ViewBuilder content: () -> Content, @ViewBuilder tabs: () -> Tabs) {
        self.content = content()
        self.controls = EmptyView()
        self.tabs = tabs()
    }
}

enum TabPanelStyle {
    static let radius: CGFloat = 10
    /// Quiet on purpose: a step off the page, in light and dark.
    static var fill: Color { Color(uiColor: .secondarySystemBackground) }
}

/// The tab row under a ``TabPanel``: one line that scrolls sideways. The
/// selected tab is bold, in the accent colour, and filled in the panel's
/// tint; the others are plain and grey.
struct PanelTabs<Value: Hashable>: View {
    /// What is being chosen, for VoiceOver. Not drawn.
    let label: LocalizedStringKey
    @Binding var selection: Value
    let options: [(value: Value, title: String)]

    init(_ label: LocalizedStringKey, selection: Binding<Value>, options: [(Value, String)]) {
        self.label = label
        self._selection = selection
        self.options = options.map { (value: $0.0, title: $0.1) }
    }

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 0) {
                ForEach(options.indices, id: \.self) { index in
                    let option = options[index]
                    let chosen = option.value == selection
                    Button {
                        selection = option.value
                    } label: {
                        Text(option.title)
                            .font(.subheadline.weight(chosen ? .semibold : .regular))
                            .lineLimit(1)
                            .fixedSize()
                            .foregroundStyle(chosen ? Color.accentColor : Color.secondary)
                            .padding(.horizontal, 14)
                            .frame(height: 36)
                            .background {
                                if chosen {
                                    UnevenRoundedRectangle(bottomLeadingRadius: TabPanelStyle.radius,
                                                           bottomTrailingRadius: TabPanelStyle.radius,
                                                           style: .continuous)
                                        .fill(TabPanelStyle.fill)
                                }
                            }
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(StillButtonStyle())
                    .accessibilityAddTraits(chosen ? .isSelected : [])
                }
            }
        }
        .transaction { $0.animation = nil }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text(label))
    }
}

extension PanelTabs where Value: CaseIterable & RawRepresentable, Value.RawValue == String {
    /// Every case of an enum, named by its raw value.
    init(_ label: LocalizedStringKey, selection: Binding<Value>) {
        self.init(label, selection: selection, options: Value.allCases.map {
            ($0, Bundle.main.localizedString(forKey: $0.rawValue, value: nil, table: nil))
        })
    }
}

/// A button that does not dim or highlight while pressed.
private struct StillButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { configuration.label }
}
