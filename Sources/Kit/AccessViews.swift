import SwiftUI

/// The app's permissions, one row each: what it is for, its live state, and the one step that moves it
/// forward. The welcome window and Settings show the same rows.
struct AccessList: View {
    let items: [AccessItem]
    /// The rows' own side padding: none in a Settings group, which has its own.
    let inset: CGFloat
    private var center = AccessCenter.shared

    init(_ items: [AccessItem], inset: CGFloat = 12) {
        self.items = items
        self.inset = inset
    }

    var body: some View {
        VStack(spacing: 0) {
            ForEach(items) { item in
                if item.id != items.first?.id {
                    Rectangle().fill(Look.divider).frame(height: 1).padding(.leading, 40 + inset)
                }
                AccessRow(item: item, prominent: center.next?.id == item.id)
                    .padding(.horizontal, inset)
            }
        }
        .onAppear { center.viewerAppeared() }
        .onDisappear { center.viewerDisappeared() }
    }
}

struct AccessRow: View {
    let item: AccessItem
    var prominent = false
    private var center = AccessCenter.shared

    init(item: AccessItem, prominent: Bool = false) {
        self.item = item
        self.prominent = prominent
    }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: item.symbol)
                .font(.system(size: 17))
                .foregroundStyle(item.isAllowed ? Look.text : Look.secondary)
                .frame(width: 28, height: 26)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text(item.title).font(Look.font(13, .medium)).foregroundStyle(Look.text)
                        .lineLimit(1).minimumScaleFactor(0.9)
                    if item.optional, !item.isAllowed {
                        Text("Optional").font(Look.font(11)).foregroundStyle(Look.tertiary)
                    }
                    Spacer(minLength: 8)
                    trailing.frame(height: 26)
                }
                if item.state == .waiting, item.isInList {
                    AccessSteps(steps: item.steps).transition(.opacity)
                } else {
                    Text(detail)
                        .font(Look.font(12))
                        .foregroundStyle(Look.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .transition(.opacity)
                }
            }
        }
        .padding(.vertical, 12)
        .animation(Look.settle, value: item.state)
        .accessibilityElement(children: .contain)
    }

    private var detail: String {
        switch item.state {
        case .allowed, .ask: item.reason
        case .waiting: "Choose Allow when macOS asks. This updates by itself."
        case .refused: "\(item.reason) It is switched off in System Settings."
        case .partial: "\(AppFacts.name) is allowed for some apps only. In the list, click ⓘ beside \(AppFacts.name) and turn on Control Your Entire Mac and All Apps."
        case .restart: "Allowed. \(AppFacts.name) needs one restart to use it."
        }
    }

    @ViewBuilder private var trailing: some View {
        switch item.state {
        case .allowed:
            HStack(spacing: 5) {
                Image(systemName: "checkmark").font(.system(size: 11, weight: .semibold)).foregroundStyle(Look.accent)
                Text("Allowed").font(Look.font(12)).foregroundStyle(Look.text)
            }
            .fixedSize()
            .transition(.opacity.combined(with: .scale(scale: 0.8, anchor: .trailing)))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(item.title) allowed")
        case .waiting:
            HStack(spacing: 10) {
                ProgressView().controlSize(.small).accessibilityLabel("Waiting for \(item.title)")
                if item.isInList { PillButton(title: "Show List") { center.openPane(item) } }
            }
            .transition(.opacity)
        case .restart:
            PillButton(title: "Restart \(AppFacts.name)", prominent: true) { center.restart() }.transition(.opacity)
        case .partial:
            PillButton(title: "Show List", prominent: prominent) { center.openPane(item) }.transition(.opacity)
        case .refused where !item.isInList:
            // macOS asks these on the spot and only once, so the switch is the way back.
            PillButton(title: "Open System Settings", prominent: prominent) { center.openPane(item) }.transition(.opacity)
        case .ask, .refused:
            PillButton(title: "Allow…", prominent: prominent) { center.request(item) }
                .accessibilityLabel("Allow \(item.title)")
                .transition(.opacity)
        }
    }
}

/// What to press in System Settings, numbered, with the words to look for standing out.
struct AccessSteps: View {
    let steps: [String]

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    if steps.count > 1 {
                        Text("\(index + 1)")
                            .font(Look.font(11, .medium))
                            .foregroundStyle(Look.onAccent)
                            .frame(width: 17, height: 17)
                            .background(Circle().fill(Look.accent))
                            .accessibilityLabel("Step \(index + 1)")
                    }
                    Text(Self.styled(step)).font(Look.font(12)).foregroundStyle(Look.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Text("This updates by itself.").font(Look.font(12)).foregroundStyle(Look.tertiary)
        }
        .padding(.top, 2)
    }

    private static func styled(_ step: String) -> AttributedString {
        var text = (try? AttributedString(markdown: step)) ?? AttributedString(step)
        for run in text.runs where run.inlinePresentationIntent?.contains(.stronglyEmphasized) == true {
            text[run.range].font = Look.font(12, .medium)
            text[run.range].foregroundColor = Look.text
        }
        return text
    }
}
