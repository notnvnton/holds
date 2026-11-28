import AppKit
import HoldsUI
import SwiftUI
import SyncCore

// First build of stage 6 (Opus), from the mockup "Mac · Event details and
// menus, same as iPhone (draft 28.11)" (MacDetails2), approved by Anton
// 2026-11-28 00:51. A click on a plan or a meeting opens this card next to
// it, in Day, 3 Days, Week, Month and the menu bar, with what the iPhone's
// details screen shows: the call, the calendar, the block, guests, place,
// notes, and the same actions.
//
// Energy rule from stage 3.7: there is one card at a time, opened from the
// grid's one click handler. Events still take no clicks of their own.

/// The card itself: the plan's details and what can be done with it.
struct DetailsCard: View {
    let model: AppModel
    let details: EventDetails
    /// Edit… : the grid opens its editor; Month first opens the day.
    let onEdit: () -> Void
    @Environment(\.colorScheme) private var scheme
    @State private var showsAllNotes = false

    static let width: CGFloat = 312

    private var item: DayItem { details.item }

    private var tint: HoldsPalette.Tint {
        details.isWork ? HoldsPalette.work(scheme) : HoldsPalette.hold(scheme)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            header
            if let call = details.call {
                callBox(call)
            }
            rows
            if let notes = details.notes {
                separator
                notesBlock(notes)
            }
            separator
            footer
        }
        .padding(.horizontal, 14)
        .padding(.top, 14)
        .padding(.bottom, 12)
        .frame(width: Self.width, alignment: .leading)
        .background(DetailsCardShape.fill(scheme), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(scheme == .dark ? Color.white.opacity(0.18) : Color.black.opacity(0.12), lineWidth: 0.5)
        )
        // Esc closes the card, as in the mockup note.
        .overlay {
            Button("") { close() }
                .keyboardShortcut(.cancelAction)
                .frame(width: 0, height: 0)
                .opacity(0)
                .accessibilityHidden(true)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Event details")
    }

    // MARK: Parts

    private var header: some View {
        HStack(alignment: .top, spacing: 9) {
            RoundedRectangle(cornerRadius: 2)
                .fill(tint.bar)
                .frame(width: 3.5)
            VStack(alignment: .leading, spacing: 3) {
                Text(details.title)
                    .font(.system(size: 15, weight: .semibold))
                    .tracking(-0.15)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                Text(details.dateLine)
                    .font(.system(size: 12.5))
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func callBox(_ call: CallLink) -> some View {
        HStack(spacing: 9) {
            Image(systemName: "video")
                .font(.system(size: 12.5))
                .foregroundStyle(tint.title)
                .frame(width: 16)
            VStack(alignment: .leading, spacing: 1) {
                Text(call.service)
                    .font(.system(size: 12.5, weight: .semibold))
                Text(call.displayText)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(call.url.absoluteString, forType: .string)
            } label: {
                Image(systemName: "doc.on.doc").font(.system(size: 11))
            }
            .buttonStyle(HoldsButtonStyle(fill: false, compact: true))
            .accessibilityLabel("Copy link")
            Button("Join") { NSWorkspace.shared.open(call.url) }
                .buttonStyle(HoldsButtonStyle(prominent: true, fill: false, compact: true))
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 9)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(LinearGradient(colors: [tint.top.opacity(0.5), tint.bottom.opacity(0.5)],
                                     startPoint: .top, endPoint: .bottom))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .stroke(tint.bar.opacity(0.4), lineWidth: 0.5)
        )
    }

    private var rows: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !details.calendarLine.isEmpty {
                row("Calendar") { Text(details.calendarLine) }
            }
            if !details.isWork, let status = blockLine {
                row("At work") {
                    HStack(spacing: 5) {
                        if let symbol = status.symbol {
                            Image(systemName: symbol)
                                .font(.system(size: 9.5, weight: .semibold))
                                .foregroundStyle(status.color ?? tint.title)
                        }
                        Text(status.text)
                    }
                    .foregroundStyle(tint.title)
                }
            }
            if let invitedBy = details.invitedBy {
                row("Invited by") { Text(invitedBy) }
            }
            if let myStatus = details.myStatus {
                row("My status") { answer(myStatus, accepted: myStatus == "Accepted") }
            }
            ForEach(Array(details.guests.enumerated()), id: \.offset) { index, guest in
                row(index == 0 ? "Guests" : "") {
                    answer(guest.status == "accepted" || guest.status.isEmpty
                           ? guest.name : "\(guest.name) · \(guest.status)",
                           accepted: guest.status == "accepted")
                }
            }
            if let place = details.place {
                row("Place") { Text(place).textSelection(.enabled) }
            }
        }
    }

    private func notesBlock(_ notes: String) -> some View {
        let long = notes.count > 220 || notes.filter(\.isNewline).count > 5
        return VStack(alignment: .leading, spacing: 5) {
            Text("Notes")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            Text(notes)
                .font(.system(size: 12.5))
                .lineSpacing(2)
                .lineLimit(showsAllNotes ? nil : 6)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
            if long && !showsAllNotes {
                Button("Show all") { showsAllNotes = true }
                    .buttonStyle(.plain)
                    .font(.system(size: 12))
                    .foregroundStyle(tint.title)
            }
        }
    }

    @ViewBuilder
    private var footer: some View {
        if details.isWork {
            HStack(spacing: 10) {
                note("Holds never changes work meetings. It only adds blocks.")
                Button("Edit in work calendar") { open(item) }
                    .buttonStyle(HoldsButtonStyle(fill: false, compact: true))
            }
        } else if let info = item.move {
            HStack(spacing: 6) {
                Button("Edit…") { onEdit() }
                    .buttonStyle(HoldsButtonStyle(fill: false, compact: true))
                Button("Move 15 minutes later") {
                    model.requestMove(item, to: info.occurrenceStart.addingTimeInterval(15 * 60))
                }
                .buttonStyle(HoldsButtonStyle(fill: false, compact: true))
                Spacer(minLength: 0)
                Button { model.requestDelete(item) } label: {
                    Text("Delete").foregroundStyle(HoldsPalette.deleteRed)
                }
                .buttonStyle(HoldsButtonStyle(fill: false, compact: true))
            }
        } else {
            HStack(spacing: 10) {
                note(details.lockedNote ?? "Holds can't change this plan.")
                Button("Open in Calendar") { open(item) }
                    .buttonStyle(HoldsButtonStyle(fill: false, compact: true))
            }
        }
    }

    private var separator: some View {
        Rectangle()
            .fill(Color.primary.opacity(0.1))
            .frame(height: 0.5)
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
            .lineSpacing(1)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func row<Value: View>(_ label: String, @ViewBuilder value: () -> Value) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(label)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .frame(width: 62, alignment: .leading)
            value()
                .font(.system(size: 12.5))
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func answer(_ text: String, accepted: Bool) -> some View {
        HStack(spacing: 5) {
            if accepted {
                Image(systemName: "checkmark.circle")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(HoldsPalette.rgb(111, 191, 142))
            }
            Text(text)
        }
    }

    /// The block's state in the words of the side panel and the mockup.
    private var blockLine: BlockLine? {
        switch item.kind {
        case .work:
            return nil
        case .personal(.blocked):
            return BlockLine(text: "Blocked. Colleagues see only “\(model.blockTitle)”", symbol: "lock.fill")
        case .personal(.pending):
            if item.isPast() {
                return BlockLine(text: "Past: Holds blocks only upcoming plans")
            }
            return BlockLine(text: "Not blocked yet", symbol: "clock", color: HoldsPalette.amber)
        case .personal(.notBlocked):
            return BlockLine(text: "Not blocked, by a rule in Settings", symbol: "minus.circle")
        }
    }

    private struct BlockLine {
        let text: String
        var symbol: String? = nil
        var color: Color? = nil
    }

    private func open(_ item: DayItem) {
        model.openInCalendar(item)
        close()
    }

    private func close() {
        withAnimation(.easeOut(duration: 0.15)) { model.closeDetails() }
    }
}

/// The card's colours, shared with its arrow.
enum DetailsCardShape {
    static func fill(_ scheme: ColorScheme) -> LinearGradient {
        LinearGradient(
            colors: scheme == .dark
                ? [HoldsPalette.rgb(52, 53, 58, 0.97), HoldsPalette.rgb(42, 43, 47, 0.97)]
                : [HoldsPalette.rgb(252, 252, 253, 0.98), HoldsPalette.rgb(243, 243, 246, 0.98)],
            startPoint: .top, endPoint: .bottom)
    }

    static func arrowFill(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? HoldsPalette.rgb(47, 48, 53) : HoldsPalette.rgb(248, 248, 250)
    }
}

/// The card placed next to its plan, with the arrow pointing at it, in the
/// grid's own coordinates. Measures the card to keep it on screen.
struct DetailsPopover: View {
    let model: AppModel
    let details: EventDetails
    /// The plan's frame.
    let anchor: CGRect
    /// The grid's width and the part of the day on screen.
    let bounds: CGRect
    let onEdit: () -> Void
    @Environment(\.colorScheme) private var scheme
    @State private var size = CGSize(width: DetailsCard.width, height: 260)

    var body: some View {
        let placement = CardPlacement.beside(anchor: anchor, size: size, bounds: bounds)
        DetailsCard(model: model, details: details, onEdit: onEdit)
            .background {
                if placement.side != .over {
                    arrow(on: placement.side)
                        .offset(y: placement.arrowY)
                        .frame(maxWidth: .infinity, maxHeight: .infinity,
                               alignment: placement.side == .right ? .topLeading : .topTrailing)
                }
            }
            .background(
                GeometryReader { geometry in
                    Color.clear
                        .onAppear { size = geometry.size }
                        .onChange(of: geometry.size) { _, new in size = new }
                }
            )
            .shadow(color: .black.opacity(scheme == .dark ? 0.55 : 0.2), radius: 22, y: 9)
            // Clicks on the card stay on the card, never reach the grid below.
            .contentShape(RoundedRectangle(cornerRadius: 12))
            .onTapGesture {}
            .offset(x: placement.origin.x, y: placement.origin.y)
            .transition(.opacity.combined(with: .scale(scale: 0.97,
                                                        anchor: placement.side == .left ? .trailing : .leading)))
            .id(details.item.ref?.eventID ?? details.title + details.dateLine)
    }

    /// A small square turned 45°, half under the card's edge.
    private func arrow(on side: CardSide) -> some View {
        Rectangle()
            .fill(DetailsCardShape.arrowFill(scheme))
            .overlay(
                Rectangle().stroke(scheme == .dark ? Color.white.opacity(0.18) : Color.black.opacity(0.12),
                                   lineWidth: 0.5)
            )
            .frame(width: 12, height: 12)
            .rotationEffect(.degrees(45))
            .offset(x: side == .right ? -6 : 6)
    }
}

/// The menu bar: the card opens inside the panel, over a dimmed day, not as
/// a window of its own (mockup MacDetails2, screen 5). A click on the dimmed
/// part closes it.
struct MenuBarDetails: View {
    let model: AppModel
    let details: EventDetails
    let onEdit: () -> Void
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        ZStack(alignment: .top) {
            Color.black.opacity(scheme == .dark ? 0.22 : 0.12)
                .contentShape(Rectangle())
                .onTapGesture { withAnimation(.easeOut(duration: 0.15)) { model.closeDetails() } }
            DetailsCard(model: model, details: details, onEdit: onEdit)
                .shadow(color: .black.opacity(scheme == .dark ? 0.55 : 0.2), radius: 22, y: 9)
                .contentShape(RoundedRectangle(cornerRadius: 12))
                .onTapGesture {}
                .padding(.top, 84)
        }
        .transition(.opacity)
    }
}
