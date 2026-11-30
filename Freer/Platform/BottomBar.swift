import SwiftUI
import UIKit

// Where a screen's buttons go on a phone: along the bottom, under the
// right thumb, in the order Freer for Android has them —
//
//     [more] [secondary …] [primary] [back]
//
// The Mac views put a pane's actions in a toolbar across the top and a
// sheet's in a footer that scrolls with its content. Both are a stretch
// on a phone held in one hand, and the system's Back button, top left, is
// the furthest point on the screen from that thumb.
//
// Back is always the last button, so the thumb learns one place for
// "leave this screen" whether the screen was pushed or presented. More,
// when a screen has one, is always the first of the buttons.
extension View {

    /// A pane's bottom bar with a More menu first, before `actions`.
    func bottomBar<More: View, Actions: View>(
        @ViewBuilder more: @escaping () -> More,
        @ViewBuilder _ actions: @escaping () -> Actions
    ) -> some View {
        modifier(BottomBar(back: nil, more: more, actions: actions))
    }

    /// A pane's bottom bar: `actions`, then Back. Takes the system Back
    /// button off the title bar; the swipe from the left edge stays.
    func bottomBar<Actions: View>(@ViewBuilder _ actions: @escaping () -> Actions) -> some View {
        modifier(BottomBar(back: nil, more: { EmptyView() }, actions: actions))
    }

    /// A screen with nothing to do but leave.
    func bottomBar(back: (() -> Void)? = nil) -> some View {
        modifier(BottomBar(back: back, more: { EmptyView() }, actions: { EmptyView() }))
    }

    /// A sheet's bottom bar. `back` is what its Cancel, Close or Later
    /// button did; nil leaves it to the system's dismiss.
    func bottomBar<Actions: View>(
        back: (() -> Void)?,
        @ViewBuilder _ actions: @escaping () -> Actions
    ) -> some View {
        modifier(BottomBar(back: back, more: { EmptyView() }, actions: actions))
    }
}

private struct BottomBar<More: View, Actions: View>: ViewModifier {
    @Environment(\.dismiss) private var dismiss
    @State private var bottomInset: CGFloat = 0
    let back: (() -> Void)?
    let more: () -> More
    let actions: () -> Actions

    /// The space under the buttons. On a phone with a home indicator the
    /// system keeps 34 points clear below the bar, most of it empty: the
    /// buttons move down into it, stopping short of the indicator itself.
    /// With no indicator, or with the keyboard up (an inset far larger
    /// than any indicator's), they keep a margin of their own.
    private var bottomPadding: CGFloat {
        bottomInset > 0 && bottomInset <= 50 ? -min(14, bottomInset - 20) : 6
    }

    func body(content: Content) -> some View {
        content
            .safeAreaInset(edge: .bottom, spacing: 0) {
                VStack(spacing: 0) {
                    Divider()
                    // Top-aligned, so the circles stay in a line when one
                    // caption takes two lines and its neighbour one.
                    HStack(alignment: .top, spacing: 0) {
                        Spacer(minLength: 0)
                        more()
                        actions()
                        Button {
                            if let back { back() } else { dismiss() }
                        } label: {
                            Label("Back", systemImage: "chevron.backward")
                        }
                    }
                    .roundButtons()
                    .padding(.horizontal, 8)
                    .padding(.top, 6)
                    .padding(.bottom, bottomPadding)
                }
                .background(.bar)
            }
            // Measured outside the bar, so it is the screen's own inset
            // and not one the bar added.
            //
            // In whole points. The inset feeds the bar's padding, and the
            // padding moves the layout the inset is read from: on a phone
            // it came back as 34 and 33.999999999999886 by turns, each
            // answer undoing the other, and the pane being pushed never
            // finished laying out — the app froze on the way in.
            .onGeometryChange(for: CGFloat.self) { $0.safeAreaInsets.bottom.rounded() } action: { bottomInset = $0 }
            .navigationBarBackButtonHidden(true)
            .background(EdgeSwipeBack())
    }
}

// MARK: - round, filled buttons

extension View {
    /// Android's buttons: a filled circle in the accent colour with the
    /// icon in white, and the button's name in small type beneath it, as
    /// Android's `BottomBarLabels` puts it. The captions can be turned
    /// off in Settings → Appearance, as on Android, for people who know
    /// the icons.
    ///
    /// Every button here is a `Label`, so it has an icon to put in the
    /// circle. A bare `Text` still works — it comes out as a capsule —
    /// but nothing in a bar should be one.
    func roundButtons() -> some View {
        self
            .labelStyle(.barIcon)
            .buttonStyle(RoundFilledButtonStyle())
    }
}

/// Where the setting is kept: for this device, whichever FID is open.
enum ButtonLabels {
    static let key = "showButtonLabels"
}

/// Set by ``BarIconLabelStyle``, so the button around it knows the
/// circle is drawn already and does not put a capsule round it as well.
private struct DrawsOwnCircleKey: PreferenceKey {
    static let defaultValue = false
    static func reduce(value: inout Bool, nextValue: () -> Bool) {
        value = value || nextValue()
    }
}

/// A `Label` in a bar draws its own circle; this only dims it while it
/// is pressed. A `Text` gets the filled capsule the bars used to have.
struct RoundFilledButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        RoundButtonBody(label: configuration.label)
            .opacity(configuration.isPressed ? 0.6 : 1)
    }
}

private struct RoundButtonBody<Content: View>: View {
    @Environment(\.isEnabled) private var isEnabled
    /// True until told otherwise: nearly every button is a `Label`, and
    /// the guess decides what the first frame looks like.
    @State private var drawsOwnCircle = true
    let label: Content

    var body: some View {
        Group {
            if drawsOwnCircle {
                label.contentShape(Rectangle())
            } else {
                label
                    .font(.body.weight(.medium))
                    .foregroundStyle(.white)
                    .tint(.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 5)
                    .frame(minWidth: 46, minHeight: 46)
                    .background(RoundFill.style(enabled: isEnabled), in: Capsule())
                    .contentShape(Capsule())
            }
        }
        .onPreferenceChange(DrawsOwnCircleKey.self) { drawsOwnCircle = $0 }
    }
}

/// The fill is the accent colour, or grey when the button is disabled —
/// still plainly a button, plainly not to be pressed. The system's own
/// filled style fades a disabled button to almost nothing, and a bar
/// with holes in it reads as a bar with fewer buttons.
private enum RoundFill {
    static func style(enabled: Bool) -> AnyShapeStyle {
        // `.tint`, not the accent colour outright: a button that asks
        // for green or red (Rate good, Rate bad) still gets it.
        enabled ? AnyShapeStyle(.tint) : AnyShapeStyle(Color(uiColor: .systemGray3))
    }
}

// MARK: - the circle and its caption

/// A label drawn as Android draws a bar button: the icon in a 46-point
/// circle, the title under it in 11-point type, two lines at most. The
/// cell is the circle and Android's margins either side, 62 points, and
/// gives way down to 50 when a bar has more buttons than a phone holds.
///
/// With the captions turned off the title is still the button's name
/// to VoiceOver; with them on, VoiceOver reads the caption.
struct BarIconLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        BarIconLabel(configuration: configuration)
    }
}

private struct BarIconLabel: View {
    @Environment(\.isEnabled) private var isEnabled
    @AppStorage(ButtonLabels.key) private var showCaption = true
    let configuration: LabelStyleConfiguration

    private var circle: some View {
        configuration.icon
            .imageScale(.large)
            .font(.body.weight(.medium))
            .foregroundStyle(.white)
            // For a spinner standing in for the icon while a button works.
            .tint(.white)
            .frame(width: 46, height: 46)
            .background(RoundFill.style(enabled: isEnabled), in: Circle())
    }

    var body: some View {
        Group {
            if showCaption {
                VStack(spacing: 3) {
                    circle
                    configuration.title
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .lineLimit(2)
                        .minimumScaleFactor(0.85)
                        .fixedSize(horizontal: false, vertical: true)
                        .opacity(isEnabled ? 1 : 0.4)
                }
                .padding(.bottom, 2)
                .frame(minWidth: 50, idealWidth: 62, maxWidth: 62)
            } else {
                Label { configuration.title } icon: { circle }
                    .labelStyle(.iconOnly)
                    .frame(minWidth: 50, idealWidth: 58, maxWidth: 58)
            }
        }
        .preference(key: DrawsOwnCircleKey.self, value: true)
    }
}

extension LabelStyle where Self == BarIconLabelStyle {
    static var barIcon: BarIconLabelStyle { BarIconLabelStyle() }
}

extension Label where Title == Text, Icon == AnyView {
    /// A bar button that is busy: a spinner in the circle in place of
    /// its icon, and its caption saying what it is doing.
    init(_ title: LocalizedStringKey, systemImage: String, busy: Bool, busyTitle: LocalizedStringKey? = nil) {
        self.init {
            Text(busy ? (busyTitle ?? title) : title)
        } icon: {
            busy ? AnyView(ProgressView().controlSize(.small)) : AnyView(Image(systemName: systemImage))
        }
    }

    /// The same, for a title worked out at run time.
    @_disfavoredOverload
    init(_ title: String, systemImage: String, busy: Bool) {
        self.init {
            Text(verbatim: title)
        } icon: {
            busy ? AnyView(ProgressView().controlSize(.small)) : AnyView(Image(systemName: systemImage))
        }
    }
}

// MARK: - the edge swipe

/// Keeps the swipe-from-the-left-edge alive on a pushed screen whose
/// Back button is hidden. UIKit ties the gesture to that button; taking
/// over as the recogniser's delegate unties it.
private struct EdgeSwipeBack: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> Probe { Probe() }
    func updateUIViewController(_ controller: Probe, context: Context) {}

    final class Probe: UIViewController, UIGestureRecognizerDelegate {
        private weak var navigation: UINavigationController?
        private weak var formerDelegate: UIGestureRecognizerDelegate?

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            guard let nav = navigationController,
                  let pop = nav.interactivePopGestureRecognizer,
                  pop.delegate !== self else { return }
            navigation = nav
            formerDelegate = pop.delegate
            pop.delegate = self
        }

        override func viewWillDisappear(_ animated: Bool) {
            super.viewWillDisappear(animated)
            // Hand the gesture back, so a screen that kept its Back
            // button behaves exactly as the system has it.
            if let pop = navigation?.interactivePopGestureRecognizer, pop.delegate === self {
                pop.delegate = formerDelegate
            }
        }

        func gestureRecognizerShouldBegin(_ recogniser: UIGestureRecognizer) -> Bool {
            // At the root there is nothing to pop, and a pop begun
            // there leaves the navigation stack frozen.
            (navigation?.viewControllers.count ?? 0) > 1
        }
    }
}
