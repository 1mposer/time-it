import SwiftUI

// MARK: Liquid Glass — the control layer (owner ruling 2026-11-04)
//
// Every control and piece of floating chrome takes Liquid Glass under iOS 26
// (`.glassEffect(.regular.interactive())` inside a `GlassEffectContainer`);
// below iOS 26 it draws thin material + the light-only hairline. Content
// cards stay opaque — glass is the layer that floats over content, never the
// content itself (HIG, Materials / Liquid Glass).

/// Groups glass pieces so the pieces in a group share one material under
/// iOS 26 (the detail's − / +, the span capsule, the edit circles, and every
/// `GlassControl`); a plain pass-through below it.
struct GlassGroup<Content: View>: View {
    let spacing: CGFloat
    @ViewBuilder let content: Content

    var body: some View {
        if #available(iOS 26, *) {
            GlassEffectContainer(spacing: spacing) { content }
        } else {
            content
        }
    }
}

/// What a glass piece draws below iOS 26.
enum GlassFallback {
    /// The flat recess-track fill (the detail's − / + pieces).
    case track
    /// Thin material with the cards' 0.5pt hairline (clear in dark, so the
    /// material alone carries the edge there) — every other glass control.
    case material
}

extension View {
    /// A glass piece's surface: interactive Liquid Glass on iOS 26 (plain
    /// glass while disabled), `fallback` below it.
    @ViewBuilder
    func glassPieceSurface<S: Shape>(in shape: S,
                                     enabled: Bool,
                                     fallback: GlassFallback) -> some View {
        if #available(iOS 26, *) {
            self.glassEffect(enabled ? Glass.regular.interactive() : Glass.regular, in: shape)
        } else {
            switch fallback {
            case .track:
                self.background(Theme.timelineTrack, in: shape)
            case .material:
                self.background(.ultraThinMaterial, in: shape)
                    .overlay(shape.stroke(Theme.cardHairline, lineWidth: Theme.cardHairlineWidth))
            }
        }
    }

    /// The one surface of every round glass button — the Settings gear, the
    /// appearance toggle, the bell, the wizard's ✕ and back, the detail's
    /// Range and Metrics circles (PR-082: "all buttons should share the
    /// liquid glass theme like the add button"). Light: the system glass
    /// alone. Dark: the same glass raised to `raisedControlFill` with a white
    /// 22% stroke, so a round button reads against pure black. `edge` says
    /// where that stroke goes on iOS 26 (`RoundGlassEdge`).
    func roundGlassSurface(enabled: Bool = true, edge: RoundGlassEdge = .insideGlass) -> some View {
        modifier(RoundGlassSurface(enabled: enabled, edge: edge))
    }

    /// The shared glass capsule: a tinted one-line label (`accentBrand`
    /// at `font`), `height` tall with `horizontalPadding` either side, on the
    /// glass capsule surface. Used by the detail's Score capsule (28pt, 13pt)
    /// and the dashboard's primary capsules (`GlassCapsule.height`, 44pt).
    func glassCapsule(font: Font,
                      height: CGFloat = GlassCapsule.height,
                      horizontalPadding: CGFloat = GlassCapsule.horizontalPadding,
                      enabled: Bool = true) -> some View {
        self.font(font)
            .foregroundStyle(Theme.accentBrand)
            .lineLimit(1)
            .padding(.horizontal, horizontalPadding)
            .frame(height: height)
            .glassPieceSurface(in: Capsule(), enabled: enabled, fallback: .material)
    }
}

/// Where a round glass surface's dark stroke goes on iOS 26. Below iOS 26
/// there is no system glass and every surface draws the stroke.
enum RoundGlassEdge {
    /// Inside the glass's content, so it swells with interactive glass under
    /// a touch; drawn over the glass it would keep its size and show as a
    /// second ring. Every round button that is pressed in place.
    case insideGlass
    /// Over the glass, where it reads exactly as the stroke token over the
    /// fill. For glass in a glass container that never moves and never
    /// takes a touch (the floating button's small discs).
    case overGlass
    /// No stroke: the glass's own lit edge is the edge. For glass outside a
    /// glass container (the floating "+", which moves), where the system
    /// draws that edge itself and a stroke of ours on the same line doubles
    /// its brightness.
    case systemOnly
}

/// The round glass button surface (see `roundGlassSurface`). The raised fill
/// and stroke tokens are clear in light, so one code path serves both modes.
private struct RoundGlassSurface: ViewModifier {
    let enabled: Bool
    let edge: RoundGlassEdge

    func body(content: Content) -> some View {
        if #available(iOS 26, *) {
            let raisedGlass = Glass.regular.tint(Theme.raisedControlFill)
            let glass = enabled ? raisedGlass.interactive() : raisedGlass
            switch edge {
            case .insideGlass:
                content
                    .overlay(raisedControlStroke)
                    .glassEffect(glass, in: Circle())
            case .overGlass:
                content
                    .glassEffect(glass, in: Circle())
                    .overlay(raisedControlStroke)
            case .systemOnly:
                content
                    .glassEffect(glass, in: Circle())
            }
        } else {
            content
                .background {
                    Circle().fill(.ultraThinMaterial)
                    Circle().fill(Theme.raisedControlFill)
                }
                .overlay(Circle().stroke(Theme.cardHairline, lineWidth: Theme.cardHairlineWidth))
                .overlay(raisedControlStroke)
        }
    }

    private var raisedControlStroke: some View {
        Circle().strokeBorder(Theme.raisedControlStroke, lineWidth: Theme.raisedControlStrokeWidth)
    }
}

/// The dashboard's glass capsule metrics.
enum GlassCapsule {
    /// The HIG minimum target — the capsule itself is the whole hit area.
    static let height: CGFloat = 44
    static let horizontalPadding: CGFloat = 20
    /// Primary actions (Enable Location, Try Again, Send a suggestion).
    static let primaryFont = Font.system(size: 15, weight: .semibold)
    /// Add Activity — the dashboard's headline action, one notch below the
    /// old 17pt / 44pt (owner report 2026-11-05): a 40pt visible capsule
    /// whose tap area is still the HIG 44pt (`addHitPadding` above and below,
    /// outside the glass).
    static let addFont = Font.system(size: 16, weight: .semibold)
    static let addHeight: CGFloat = 40
    static let addHorizontalPadding: CGFloat = 18
    /// The vertical padding outside the Add capsule's glass that restores
    /// the 44pt hit target: (44 − 40) / 2 = 2.
    static let addHitPadding: CGFloat = (height - addHeight) / 2
    /// A disabled capsule (the Activity-limit state) draws at half strength.
    static let disabledOpacity: Double = 0.5
}

/// A glass control with the shared press feel: `PressStyle` on touch-down,
/// the lift-and-fall (`liftOnRelease`, skipped under Reduce Motion) on
/// release, and a light impact only when the control presents a sheet
/// (`presentsSheet`) — never on an inline action. `label` draws its own
/// glass surface (`glassCapsule` / `glassPieceSurface`); this wraps it in
/// its own glass container. Accessibility identifier/label go on the
/// button itself so XCUI finds the control, not the container.
struct GlassControl<Label: View>: View {
    var presentsSheet = false
    var identifier: String
    var accessibilityLabel: String? = nil
    let action: () -> Void
    @ViewBuilder let label: Label

    @State private var liftTick = 0
    @State private var hapticTick = 0

    var body: some View {
        GlassGroup(spacing: 0) {
            Button {
                liftTick += 1
                if presentsSheet { hapticTick += 1 }
                action()
            } label: {
                label
                    .liftOnRelease(trigger: liftTick)
                    .contentShape(Rectangle())
            }
            .buttonStyle(PressStyle())
            .sensoryFeedback(.impact(weight: .light), trigger: hapticTick)
            .accessibilityIdentifier(identifier)
            .modifier(OptionalAccessibilityLabel(label: accessibilityLabel))
        }
    }
}

private struct OptionalAccessibilityLabel: ViewModifier {
    let label: String?

    func body(content: Content) -> some View {
        if let label {
            content.accessibilityLabel(label)
        } else {
            content
        }
    }
}

// MARK: Accent-tinted glass — the wizard's primary action (owner rulings 2026-11-11)

extension View {
    /// The primary glass button's surface (Next / Save in the wizard):
    /// Liquid Glass tinted with the wizard's blue on iOS 26, the opaque fill
    /// below it. Pressed takes `wizardFillPressed`; disabled the disabled
    /// fill. The label is `Theme.onFill` (white).
    @ViewBuilder
    func glassPrimarySurface<S: Shape>(in shape: S, enabled: Bool, pressed: Bool = false) -> some View {
        let fill = !enabled ? Theme.disabledFill : (pressed ? Theme.wizardFillPressed : Theme.wizardFill)
        if #available(iOS 26, *) {
            let tinted = Glass.regular.tint(fill)
            self.glassEffect(enabled ? tinted.interactive() : tinted, in: shape)
        } else {
            self.background(fill, in: shape)
        }
    }
}

/// The wizard's primary button: the tinted-glass capsule that swaps to the
/// pressed fill on touch-down and keeps the shared press scale.
struct PrimaryGlassButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        let pressed = configuration.isPressed
        return configuration.label
            .foregroundStyle(isEnabled ? Theme.onFill : Theme.disabledLabel)
            .glassPrimarySurface(in: Capsule(), enabled: isEnabled, pressed: pressed)
            .scaleEffect(pressed && !reduceMotion ? Theme.Motion.pressScale : 1)
            .animation(pressed ? nil : Theme.Motion.pressRelease, value: pressed)
    }
}
