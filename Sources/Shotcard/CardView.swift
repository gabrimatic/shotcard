import AppKit
import SwiftUI

/// Everything a card can ask the app to do.
@MainActor
struct CardHandlers {
    var copy: (CardModel) -> Void = { _ in }
    var saveAs: (CardModel) -> Void = { _ in }
    var reveal: (CardModel) -> Void = { _ in }
    var annotate: (CardModel) -> Void = { _ in }
    var copyText: (CardModel) -> Void = { _ in }
    var runInsight: (CardModel) -> Void = { _ in }
    var copyDescription: (CardModel) -> Void = { _ in }
    var openLink: (CardModel) -> Void = { _ in }
    var pin: (CardModel) -> Void = { _ in }
    var trash: (CardModel) -> Void = { _ in }
    var trim: (CardModel) -> Void = { _ in }
    var gif: (CardModel) -> Void = { _ in }
    var close: (CardModel) -> Void = { _ in }
    /// The card's right-click menu.
    var menu: (CardModel) -> NSMenu? = { _ in nil }
    /// Builds the drag source for a card's thumbnail.
    var dragSource: (CardModel) -> AnyView = { _ in AnyView(Color.clear) }

    /// What a card's row of tools and its menu offer, in order.
    func tools(for card: CardModel, gifski: Bool) -> [ToolItem] {
        var items: [ToolItem] = [ToolItem(symbol: "folder", label: "Show in Finder") { reveal(card) }]
        switch card.capture.kind {
        case .image:
            items.append(ToolItem(symbol: "pencil.tip.crop.circle", label: "Annotate") { annotate(card) })
            if let r = card.recognition, r.hasText {
                items.append(ToolItem(symbol: "text.viewfinder", label: "Copy Text") { copyText(card) })
            }
            if card.recognition?.link != nil {
                items.append(ToolItem(symbol: "safari", label: "Open Link from QR Code") { openLink(card) })
            }
            // Its place is held while the model looks, and it switches on when the description is there.
            if card.insight != nil || card.looking {
                items.append(ToolItem(symbol: "text.below.photo", label: "Copy Description", enabled: card.insight != nil) { copyDescription(card) })
            }
        case .video:
            items.append(ToolItem(symbol: "timeline.selection", label: "Trim in QuickTime Player") { trim(card) })
            if gifski {
                items.append(ToolItem(symbol: "photo.stack", label: "Convert to GIF with Gifski") { gif(card) })
            }
        }
        items.append(ToolItem(symbol: "trash", label: "Move to Trash") { trash(card) })
        return items
    }
}

/// The whole stack, laid out bottom-up from the panel's corner.
struct StackView: View {
    @Bindable var stack: StackModel
    var handlers: CardHandlers

    var body: some View {
        let alignment: Alignment = stack.corner == .bottomRight ? .bottomTrailing : .bottomLeading
        ZStack(alignment: .bottom) {
            ForEach(stack.cards) { card in
                let depth = stack.depth(of: card)
                let place = StackLayout.placement(depth: depth, expanded: stack.expanded)
                let swiping = frontSwiping(before: depth)
                // Opening up (fan out, coming to the front, the card ahead swiped aside) is
                // immediate; closing waits until the card in front has landed over it, so no hard
                // edge or half-faded picture ever shows through a card that is still arriving.
                let opening = stack.expanded || depth == 0 || swiping
                let reveal = opening ? stack.policy.layout : stack.policy.layout.delay(stack.policy.full ? 0.38 : 0.2)
                // The picture of a card going behind fades with the arrival, while the incoming card
                // covers it; only a swipe springing back waits until the swiped card has landed.
                let content = opening || !stack.settlingSwipe ? stack.policy.layout : reveal
                CardView(card: card, stack: stack, handlers: handlers, depth: depth, uncovered: swiping, contentAnimation: content)
                    .mask(alignment: .top) {
                        // Cuts a card behind another to its sliver. The cut is wide and tall enough
                        // that the card's own shadow and glass edge are never trimmed to a rectangle:
                        // it reaches past the sides and the top, and past the bottom once the card shows in full.
                        let height = StackLayout.visibleHeight(depth: depth, expanded: stack.expanded, frontSwiping: swiping)
                        let full = StackLayout.cardSize.height
                        let below = StackLayout.shadowReach * min(max(height - (full - 24), 0) / 24, 1)
                        Rectangle()
                            .frame(width: StackLayout.cardSize.width + StackLayout.shadowReach * 2,
                                   height: height + StackLayout.shadowReach + below)
                            .offset(y: -StackLayout.shadowReach)
                            .animation(reveal, value: height)
                    }
                    .scaleEffect(place.scale, anchor: .top)
                    .offset(y: -place.lift)
                    .opacity(place.opacity)
                    .zIndex(Double(stack.cards.count - depth))
                    .transition(.asymmetric(insertion: arrival, removal: removal(for: card)))
            }
        }
        .frame(width: StackLayout.cardSize.width)
        // The count sits on the front card's corner, outside every card's mask, so nothing trims it.
        .overlay(alignment: .topTrailing) {
            if !stack.expanded, stack.cards.count > 1, let front = stack.ordered.first {
                CountBadge(count: stack.cards.count, hidden: stack.revealsControls(front))
                    .offset(x: front.swipeOffset + 10, y: -10)
                    .opacity(front.swipeArmed ? 0.72 : 1)
                    .transition(.opacity)
            }
        }
        .padding(StackLayout.margin)
        .padding(stack.corner == .bottomRight ? .trailing : .leading, stack.edgeExtra)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: alignment)
    }

    /// A card in front of this one is being swiped aside, so this one shows in full beneath it.
    private func frontSwiping(before depth: Int) -> Bool {
        stack.ordered.prefix(depth).contains { $0.swipeOffset != 0 }
    }

    private var arrival: AnyTransition {
        guard stack.policy.full else { return .opacity }
        return .modifier(active: CardMotion(x: StackLayout.cardSize.width * 0.55 * stack.corner.edgeSign,
                                            scale: 0.86, opacity: 0, blur: 10),
                         identity: CardMotion())
    }

    private func removal(for card: CardModel) -> AnyTransition {
        guard stack.policy.full else { return .opacity }
        let edge = stack.corner.edgeSign
        switch card.exit {
        case .swipe:
            return .modifier(active: CardMotion(x: (StackLayout.cardSize.width + StackLayout.margin * 2) * edge, opacity: 0),
                             identity: CardMotion())
        case .trash:
            return .modifier(active: CardMotion(y: 24, scale: 0.7, opacity: 0, blur: 6), identity: CardMotion())
        case .dropped:
            return .modifier(active: CardMotion(scale: 1.06, opacity: 0, blur: 4), identity: CardMotion())
        case .fade, .none:
            return .modifier(active: CardMotion(x: StackLayout.cardSize.width * 0.3 * edge, scale: 0.94, opacity: 0, blur: 4),
                             identity: CardMotion())
        }
    }
}

/// Offset, scale, fade and blur in one modifier, so arrivals and exits morph as one motion.
struct CardMotion: ViewModifier {
    var x: CGFloat = 0
    var y: CGFloat = 0
    var scale: CGFloat = 1
    var opacity: Double = 1
    var blur: CGFloat = 0

    func body(content: Content) -> some View {
        content
            .blur(radius: blur)
            .scaleEffect(scale)
            .offset(x: x, y: y)
            .opacity(opacity)
    }
}

/// How many captures are in the deck: a round ink capsule with an ice digit and a hairline.
struct CountBadge: View {
    let count: Int
    var hidden = false

    var body: some View {
        Text("\(count)")
            .font(Look.font(12, .medium).monospacedDigit())
            .foregroundStyle(Look.ice)
            .frame(minWidth: 22, minHeight: 22)
            .padding(.horizontal, count >= 10 ? 5 : 0)
            .background(Capsule().fill(Look.ink))
            .overlay(Capsule().strokeBorder(Look.ice.opacity(0.25), lineWidth: 0.5))
            .contentTransition(.numericText())
            .opacity(hidden ? 0 : 1)
            .animation(.smooth(duration: 0.2), value: hidden)
            .allowsHitTesting(false)
            .accessibilityLabel("\(count) captures")
    }
}

struct CardView: View {
    @Bindable var card: CardModel
    @Bindable var stack: StackModel
    var handlers: CardHandlers
    var depth: Int
    /// The card in front of this one is being swiped aside, so this one is in plain view.
    var uncovered = false
    /// How the picture shows and hides, in step with the stack's mask.
    var contentAnimation: Animation = .default

    @Environment(\.colorScheme) private var colorScheme
    /// The controls stay up while a confirmation shows, so the next tool is one click away; the
    /// confirmation takes the place of the two buttons in the middle.
    private var reveal: Bool { stack.revealsControls(card) && !card.showsFix }
    /// Cards behind the front one in a collapsed deck show only their glass, so the deck
    /// reads as one stack rather than a pile of pictures. A card uncovered by a swipe shows
    /// its picture at once, so nothing pops in when the front card leaves.
    private var showsContent: Bool { stack.expanded || depth == 0 || uncovered }
    private var capture: Capture { card.capture }
    /// The label of the control under the pointer, while the controls show.
    private var pointed: String? { stack.pointed.flatMap { $0.card == card.id ? $0.label : nil } }
    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: StackLayout.cornerRadius, style: .continuous) }

    var body: some View {
        ZStack {
            thumbnail
                .opacity(showsContent ? 1 : 0)
                .animation(contentAnimation, value: showsContent)
            if capture.kind == .video {
                durationBadge
                    .opacity(reveal || !showsContent ? 0 : 1)
                    .animation(contentAnimation, value: showsContent)
            }
            if showsContent, !reveal, card.feedback == nil, !card.showsFix, let insight = card.insight {
                insightStrip(insight)
                    .transition(.opacity)
            }
            if showsContent, !reveal, card.justCopied {
                copiedNote.transition(.opacity)
            }
            // Controls sit on the picture, so they use the dark look of media controls in
            // both appearances, each on a dark base that keeps it legible on any image.
            controls
                .environment(\.colorScheme, stack.reduceTransparency ? colorScheme : .dark)
                // Never fully transparent: SwiftUI drops a fully transparent view from the accessibility
                // tree, and then Voice Control, Switch Control and any accessibility client cannot
                // reach Copy, Save As or the tools until the pointer hovers. Hit testing stays off,
                // so a click on a resting card still opens it.
                .opacity(reveal ? 1 : 0.001)
                .allowsHitTesting(reveal)
            caption
            if card.showsFix, case .fix(let cause, let fix)? = card.insight?.action {
                fixSheet(cause: cause, fix: fix)
                    .transition(.opacity)
            }
            if let feedback = card.feedback {
                FeedbackPill(feedback: feedback, solid: stack.reduceTransparency)
                    .transition(.scale(scale: 0.8).combined(with: .opacity))
            }
        }
        .padding(StackLayout.inset)
        .frame(width: StackLayout.cardSize.width, height: StackLayout.cardSize.height)
        .containerShape(shape)
        .background { surface }
        .overlay {
            if stack.increaseContrast || stack.reduceTransparency {
                shape.strokeBorder(Look.text.opacity(stack.increaseContrast ? 0.55 : 0.18), lineWidth: 1)
            }
        }
        .opacity(card.swipeArmed || card.lifted ? 0.72 : 1)
        .offset(x: card.swipeOffset)
        .animation(stack.policy.reveal, value: reveal)
        .animation(stack.policy.reveal, value: card.feedback)
        .animation(stack.policy.reveal, value: card.insight)
        .animation(stack.policy.reveal, value: card.looking)
        .animation(stack.policy.reveal, value: card.showsFix)
        .animation(stack.policy.reveal, value: card.swipeArmed)
        .animation(stack.policy.reveal, value: card.lifted)
        .animation(stack.policy.reveal, value: card.justCopied)
        .animation(.easeOut(duration: 0.12), value: pointed)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityAction(named: "Copy") { handlers.copy(card) }
        .accessibilityAction(named: "Close") { handlers.close(card) }
    }

    private var accessibilityLabel: String {
        var label = card.insight?.caption ?? capture.accessibilityName
        if let d = capture.duration { label += ", \(Capture.formatDuration(d)) long" }
        if let r = card.recognition, r.hasText { label += ", contains text" }
        return label
    }

    // MARK: Surface

    @ViewBuilder private var surface: some View {
        if stack.reduceTransparency {
            shape.fill(Look.ground)
                .shadow(color: Look.ink.opacity(0.25), radius: 12, y: 4)
        } else {
            Color.clear.glassEffect(.regular, in: shape)
        }
    }

    // MARK: Thumbnail

    private var thumbnail: some View {
        let inner = ConcentricRectangle(corners: .concentric(minimum: 10), isUniform: true)
        return ZStack {
            if let image = capture.thumbnail {
                Image(decorative: image, scale: 2)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .clipShape(inner)
                    .overlay { inner.stroke(Look.text.opacity(0.12), lineWidth: 1) }
            } else {
                MissingPreview(kind: capture.kind, name: capture.name)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay { handlers.dragSource(card) }
        .accessibilityHidden(true)
    }

    private var durationBadge: some View {
        VStack {
            Spacer()
            HStack {
                Label(capture.duration.map(Capture.formatDuration) ?? "Video", systemImage: "play.fill")
                    .font(Look.font(11, .medium).monospacedDigit())
                    .labelStyle(.titleAndIcon)
                    .foregroundStyle(Look.ice)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Capsule().fill(Look.ink.opacity(stack.reduceTransparency ? 0.9 : 0.6)))
                    .glassEffect(stack.reduceTransparency ? .identity : .clear, in: Capsule())
                Spacer()
            }
        }
        .padding(8)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// Says that the capture is on the clipboard, for the first moments.
    private var copiedNote: some View {
        Label("Copied", systemImage: "checkmark")
            .font(Look.font(11, .medium))
            .labelStyle(.titleAndIcon)
            .foregroundStyle(Look.onAccent)
            .padding(.horizontal, 9)
            .frame(height: 22)
            .background(Capsule().fill(Look.accent))
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .padding(6)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    // MARK: What Apple Intelligence saw

    /// The name it gave the shot and the next step, on the picture, one click away with no hover.
    private func insightStrip(_ insight: ShotInsight) -> some View {
        VStack {
            Spacer()
            HStack(spacing: 6) {
                Text(insight.name)
                    .font(Look.font(11, .medium))
                    .foregroundStyle(Look.ice)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Capsule().fill(Look.ink.opacity(stack.reduceTransparency ? 0.9 : 0.6)))
                    .glassEffect(stack.reduceTransparency ? .identity : .clear, in: Capsule())
                    .accessibilityHidden(true)
                Spacer(minLength: 0)
                if let action = insight.action { insightButton(action) }
            }
        }
        .padding(6)
    }

    private func insightButton(_ action: ShotAction) -> some View {
        Button { handlers.runInsight(card) } label: {
            Text(action.title)
                .font(Look.font(11, .medium))
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, 10)
                .frame(height: 24)
                .contentShape(Capsule())
        }
        .buttonStyle(PressableStyle())
        .foregroundStyle(Look.onAccent)
        .modifier(GlassCapsule(solid: stack.reduceTransparency, tint: Look.accent, lit: pointed == action.title))
        .accessibilityLabel(action.title)
    }

    private func fixSheet(cause: String, fix: String) -> some View {
        Button { handlers.runInsight(card) } label: {
            VStack(alignment: .leading, spacing: 8) {
                Text(cause).foregroundStyle(Look.ice)
                Text(fix).foregroundStyle(Look.ice)
                    .font(Look.font(13, .medium))
                Spacer(minLength: 0)
            }
            .font(Look.font(13))
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .padding(12)
            .background(ConcentricRectangle(corners: .concentric(minimum: 10), isUniform: true).fill(Look.ink.opacity(0.92)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(cause) \(fix)")
        .accessibilityHint("Closes this.")
    }

    // MARK: Controls

    private static let close = "Close", pin = "Pin to Screen", save = "Save As…"
    private var copyTitle: String { capture.kind == .image ? "Copy" : "Copy File" }

    private var controls: some View {
        GlassEffectContainer(spacing: 8) {
            VStack(spacing: 0) {
                HStack {
                    placed(Self.close, CircleGlassButton(symbol: "xmark", label: Self.close, pointed: pointed == Self.close, solid: stack.reduceTransparency) { handlers.close(card) })
                    Spacer()
                    if let action = card.insight?.action { placed(action.title, insightButton(action)) }
                    Spacer()
                    if capture.kind == .image {
                        placed(Self.pin, CircleGlassButton(symbol: "pin", label: Self.pin, pointed: pointed == Self.pin, solid: stack.reduceTransparency) { handlers.pin(card) })
                    }
                }
                Spacer(minLength: 0)
                // A confirmation takes the place of these two for its moment. They leave the view while it
                // shows: glass drawn by the container does not fade with its content's opacity.
                ZStack {
                    if card.feedback == nil {
                        HStack(spacing: 8) {
                            placed(copyTitle, PillGlassButton(title: copyTitle, prominent: true, pointed: pointed == copyTitle, solid: stack.reduceTransparency) { handlers.copy(card) })
                            placed(Self.save, PillGlassButton(title: Self.save, pointed: pointed == Self.save, solid: stack.reduceTransparency) { handlers.saveAs(card) })
                        }
                        .transition(.opacity)
                    }
                }
                .frame(height: 30)
                Spacer(minLength: 0)
                ToolRow(items: tools, pointed: pointed, solid: stack.reduceTransparency) { placed($0, $1) }
            }
            .padding(6)
        }
    }

    /// The name of the icon under the pointer, at once: above the row of tools, or under the button in a corner.
    @ViewBuilder private var caption: some View {
        let isTool = tools.contains { $0.label == pointed && $0.enabled }
        if let pointed, isTool || pointed == Self.close || pointed == Self.pin {
            ToolCaption(text: pointed, solid: stack.reduceTransparency)
                .environment(\.colorScheme, stack.reduceTransparency ? colorScheme : .dark)
                .padding(isTool ? .bottom : .top, 39)
                .padding(.horizontal, 6)
                .frame(maxWidth: .infinity, maxHeight: .infinity,
                       alignment: isTool ? .bottom : pointed == Self.close ? .topLeading : .topTrailing)
                .id(pointed)
                .transition(.opacity)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }

    private var tools: [ToolItem] { handlers.tools(for: card, gifski: stack.gifskiInstalled) }

    /// Reports where a control sits, so the one under the pointer can be found.
    private func placed(_ label: String, _ content: some View) -> some View {
        content
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { stack.place(label, of: card.id, at: $0) }
            .onDisappear { stack.place(label, of: card.id, at: nil) }
    }
}

struct ToolItem: Identifiable {
    var id: String { symbol }
    let symbol: String
    let label: String
    /// False while the tool's place is held for something that is still on its way.
    var enabled = true
    let action: () -> Void
}

/// The card's tools share one clear glass capsule, the way a toolbar groups related items. The tool
/// under the pointer lights up, and the card names it.
struct ToolRow<Placed: View>: View {
    let items: [ToolItem]
    /// The label of the tool under the pointer.
    var pointed: String?
    var solid: Bool
    /// Wraps each tool so that its place in the panel is known.
    @ViewBuilder var placed: (String, AnyView) -> Placed

    var body: some View {
        HStack(spacing: 2) {
            ForEach(items) { item in placed(item.label, AnyView(button(item))) }
        }
        .padding(.horizontal, 4)
        .modifier(GlassCapsule(solid: solid))
        .animation(.easeOut(duration: 0.12), value: pointed)
    }

    private func button(_ item: ToolItem) -> some View {
        Button(action: item.action) {
            Image(systemName: item.symbol)
                .font(.system(size: 13, weight: .semibold))
                .frame(width: 30, height: 28)
                .background(Circle().fill((solid ? Look.text : Look.ice).opacity(pointed == item.label && item.enabled ? 0.2 : 0)).padding(1))
                .contentShape(Rectangle())
        }
        .buttonStyle(PressableStyle())
        .foregroundStyle(solid ? Look.text : Look.ice)
        .opacity(item.enabled ? 1 : 0.35)
        .disabled(!item.enabled)
        .accessibilityLabel(item.label)
    }
}

/// The name of the tool under the pointer: an ink capsule with ice text, like the other notes on a picture.
struct ToolCaption: View {
    let text: String
    var solid: Bool

    var body: some View {
        Text(text)
            .font(Look.font(11, .medium))
            .foregroundStyle(solid ? Look.text : Look.ice)
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 9)
            .frame(height: 20)
            .background(Capsule().fill(solid ? Look.ground : Look.ink.opacity(0.86)))
            .overlay(Capsule().strokeBorder(solid ? Look.hairline : Look.ice.opacity(0.25), lineWidth: 0.5))
    }
}

/// A plain icon button that squishes a little while pressed.
struct PressableStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.86 : 1)
            .opacity(configuration.isPressed ? 0.7 : 1)
            .animation(.snappy(duration: 0.18), value: configuration.isPressed)
    }
}

/// The base of a control on the picture: a tint, or dark enough to read over anything. It lightens a step
/// under the pointer.
struct GlassCapsule: ViewModifier {
    var solid: Bool
    var tint: Color?
    var lit = false

    func body(content: Content) -> some View {
        content
            .background(Capsule().fill((solid && tint == nil ? Look.text : Look.ice).opacity(lit ? 0.18 : 0)))
            // Solid means solid: the opaque ground under the text colour, so a control reads over any picture.
            .background(Capsule().fill(tint ?? (solid ? Look.ground : Look.ink.opacity(0.62))))
            .overlay(Capsule().strokeBorder(solid ? Look.hairline : Look.ice.opacity(tint == nil ? 0.25 : 0), lineWidth: 0.75))
            .glassEffect(solid ? .identity : .clear.interactive(), in: Capsule())
            .animation(.easeOut(duration: 0.12), value: lit)
    }
}

struct CircleGlassButton: View {
    let symbol: String
    let label: String
    /// The pointer is on it: the base lightens a step.
    var pointed = false
    var solid: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .bold))
                .frame(width: 26, height: 26)
                .contentShape(Circle())
        }
        .buttonStyle(PressableStyle())
        .foregroundStyle(solid ? Look.text : Look.ice)
        // A dark base under clear glass, so the glyph reads over any picture.
        .background(Circle().fill((solid ? Look.text : Look.ice).opacity(pointed ? 0.2 : 0)))
        .background(Circle().fill(solid ? Look.ground : Look.ink.opacity(0.62)))
        .overlay(Circle().strokeBorder(solid ? Look.hairline : Look.ice.opacity(pointed ? 0.5 : 0.25), lineWidth: 0.75))
        .animation(.easeOut(duration: 0.12), value: pointed)
        .glassEffect(solid ? .identity : .clear.interactive(), in: Circle())
        .accessibilityLabel(label)
    }
}

/// The card's two main actions. The card's panel never becomes key, and system button styles
/// draw as inactive there, so these are custom glass capsules: the primary one on an accent
/// base, the other clear glass, as Apple's controls over media.
struct PillGlassButton: View {
    let title: String
    var prominent = false
    var pointed = false
    var solid: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(Look.font(13, .medium))
                .padding(.horizontal, 14)
                .frame(minWidth: 72)
                .frame(height: 30)
                .contentShape(Capsule())
        }
        .buttonStyle(PressableStyle())
        .foregroundStyle(prominent ? Look.onAccent : solid ? Look.text : Look.ice)
        .modifier(GlassCapsule(solid: solid, tint: prominent ? Look.accent : nil, lit: pointed))
        .accessibilityLabel(title)
    }
}

struct FeedbackPill: View {
    let feedback: CardFeedback
    var solid: Bool
    @State private var bounce = 0
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Label {
            Text(feedback.text).foregroundStyle(solid ? Look.text : Look.ice)
        } icon: {
            Image(systemName: feedback.symbol)
                .foregroundStyle(feedback.isError ? Look.failure : (solid ? Look.text : Look.ice))
                .symbolEffect(.bounce, value: bounce)
        }
            .font(Look.font(13, .medium))
            .symbolRenderingMode(.hierarchical)
            .padding(.horizontal, 14)
            .frame(height: 34)
            // A HUD over the picture: a dark base under clear glass, so white text reads on any image.
            .background(Capsule().fill(solid ? Look.ground : Look.ink.opacity(0.7)))
            .overlay(Capsule().strokeBorder(solid ? Look.hairline : Look.ice.opacity(0.25), lineWidth: 0.5))
            .glassEffect(solid ? .identity : .clear, in: Capsule())
            .environment(\.colorScheme, solid ? colorScheme : .dark)
            .onAppear { bounce += 1 }
            .accessibilityElement(children: .combine)
    }
}

struct MissingPreview: View {
    let kind: CaptureKind
    let name: String

    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: kind == .video ? "film" : "photo")
                .font(.system(size: 30, weight: .light))
                .foregroundStyle(Look.secondary)
            Text(name)
                .font(Look.font(11))
                .foregroundStyle(Look.secondary)
                .lineLimit(2)
                .truncationMode(.middle)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 12)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(ConcentricRectangle(corners: .concentric(minimum: 10), isUniform: true).fill(Look.text.opacity(0.06)))
    }
}
