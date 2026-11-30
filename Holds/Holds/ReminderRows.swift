import HoldsUI
import SwiftUI
import SyncCore

// Build 6D, mockup "Mac · Reminders in menu bar and window" (S6dMacReminders,
// "ок" Anton 2026-11-28 13:13): reminders with a time, as on iPhone. A slim
// row with a circle at the reminder's time, over the events; no block, not
// counted in the day's summary. The circle ticks it: a sage check, the
// title fades, and after 0.6 s it is written as done in Reminders.
//
// The energy rule holds: the rows take no clicks and have no hover of their
// own. The grid's one mouse handler finds them by their frames
// (`MacReminderLook.rect`), and only `ReminderHoverLayer` follows the pointer.
//
// Build 6D.2, mockup S6d2Reminders ("да" Anton 2026-11-28 14:03): a click on
// the row opens the reminder's card (`ReminderCard`), as for a plan; "+N"
// unfolds the list of the whole group (`MacReminderFold`), where the circle
// ticks too; the soft ring became a glow (`TickGlow`) that fades in and out,
// on one centre with the circle.

enum MacReminderLook {
    /// The grid's drag names a reminder by this before its id (6L).
    static let dragPrefix = "rem|"

    /// Height of the row in the grid: half an hour at 36 points an hour.
    static let rowHeight: CGFloat = 18
    /// From the row's left edge: the circle and the room around it that
    /// ticks it.
    static let tickZone: CGFloat = 24

    /// Narrow week columns: no time on the right.
    static func isCompact(dayWidth: CGFloat) -> Bool {
        dayWidth < 120
    }

    /// The narrowest column for reminders side by side (build 6D.1).
    static let minColumn: CGFloat = 90

    /// Build 6D.2: the circle has a fixed frame, 12 points, 6 from the row's
    /// left edge, so the glow can sit on its exact centre. In 6D.1 the ring
    /// was placed at a guessed 11.5 and looked off.
    static let circleSize: CGFloat = 12
    static let rowPadding: CGFloat = 6

    static func circleCenter(in rect: CGRect) -> CGPoint {
        CGPoint(x: rect.minX + rowPadding + circleSize / 2, y: rect.midY)
    }

    /// Where the day's reminders sit, in time order: at their time, across
    /// the day, side by side when they share a time (`ReminderStack`), and
    /// "+N" where more share it than fit.
    static func layout(_ day: [ReminderItem], dayStart: Date, dayIndex: Int, dayWidth: CGFloat,
                       metrics: GridMetrics, events: [GridEntry] = []) -> (rows: [ReminderPlacement], more: [ReminderMore]) {
        let width = max(dayWidth - 2, 10)
        let left = metrics.labelWidth + metrics.gap + CGFloat(dayIndex) * dayWidth
        func frame(_ column: Int, _ columns: Int, _ top: CGFloat) -> CGRect {
            let slot = width / CGFloat(columns)
            return CGRect(x: left + slot * CGFloat(column), y: top, width: slot - (column < columns - 1 ? 2 : 0),
                          height: rowHeight)
        }
        // Build 6P: a reminder that meets an event stands beside it
        // (`DayShare`); the rest share the day among themselves, as before.
        let slots = metrics.share(entries: events, reminderDues: day.map(\.due), rowHeight: rowHeight,
                                  dayStart: dayStart).reminders
        let ys = day.map { metrics.reminderTop($0.due, dayStart: dayStart, rowHeight: rowHeight) }
        let apart = day.indices.filter { slots[$0] == nil }
        let apartYs = apart.map { ys[$0] }
        let stack = ReminderStack.layout(apartYs, rowHeight: rowHeight, maxColumns: Int(width / minColumn))
        var placed: [(index: Int, rect: CGRect)] = stack.places.map { (apart[$0.index], frame($0.column, $0.columns, $0.top)) }
        for index in day.indices {
            if let slot = slots[index] { placed.append((index, frame(slot.column, slot.columns, ys[index]))) }
        }
        let rows = placed.sorted { $0.index < $1.index }.map { ReminderPlacement(reminder: day[$0.index], rect: $0.rect) }
        let more = stack.more.map { item -> ReminderMore in
            // Build 6D.2: the whole group, for the list that unfolds from "+N".
            let group = ReminderStack.group(at: item.top, in: apartYs, rowHeight: rowHeight) ?? 0..<0
            return ReminderMore(id: "\(dayIndex)|\(item.top)", text: ReminderStack.moreText(item),
                                rect: frame(item.column, item.columns, item.top),
                                reminders: group.map { day[apart[$0]] },
                                groupRect: CGRect(x: left, y: item.top, width: width, height: rowHeight))
        }
        return (rows, more)
    }

    static func fill(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color.white.opacity(0.06) : Color.black.opacity(0.04)
    }

    static func edge(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color.white.opacity(0.14) : Color.black.opacity(0.12)
    }

    static func text(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? HoldsPalette.rgb(235, 235, 245, 0.92) : HoldsPalette.rgb(29, 29, 31)
    }

    static func secondary(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? HoldsPalette.rgb(235, 235, 245, 0.62) : HoldsPalette.rgb(60, 60, 67, 0.72)
    }

    static func circle(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? HoldsPalette.rgb(235, 235, 245, 0.78) : HoldsPalette.rgb(60, 60, 67, 0.72)
    }

    /// The check: sage, a little darker in light appearance so it shows.
    static func tick(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? HoldsPalette.rgb(125, 189, 175) : HoldsPalette.rgb(79, 143, 131)
    }
}

/// The circle of a reminder, or a sage check once it is ticked: the same
/// size, so nothing moves.
struct MacTickMark: View {
    let done: Bool
    var size: CGFloat = 11
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        // Build 6D.2: a shape, not the SF Symbol, so the circle sits exactly
        // on its frame's centre and the glow on it (`TickCircle`).
        TickCircle(done: done, size: size, ring: MacReminderLook.circle(scheme), fill: MacReminderLook.tick(scheme),
                   check: scheme == .dark ? HoldsPalette.rgb(14, 15, 17) : Color.white)
            .frame(width: size + 1, height: size + 1)
    }
}

/// The reminder in the grid: circle, title, and its time when there is room.
struct MacReminderRow: View {
    let reminder: ReminderItem
    let compact: Bool
    var done = false
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 5, style: .continuous)
        HStack(spacing: 5) {
            MacTickMark(done: done)
            Text(reminder.title.isEmpty ? "(No title)" : reminder.title)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(done ? MacReminderLook.secondary(scheme) : MacReminderLook.text(scheme))
                .lineLimit(1)
            Spacer(minLength: 0)
            if !compact {
                Text(ClockText.time(reminder.due))
                    .font(.system(size: 10.5).monospacedDigit())
                    .foregroundStyle(MacReminderLook.secondary(scheme))
                    .lineLimit(1)
                    .fixedSize()
            }
        }
        .padding(.horizontal, MacReminderLook.rowPadding)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .background(shape.fill(MacReminderLook.fill(scheme)))
        .overlay(shape.strokeBorder(MacReminderLook.edge(scheme), lineWidth: 0.5))
        .opacity(done ? 0.75 : 1)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Reminder: \(reminder.title), \(ClockText.time(reminder.due))")
        .accessibilityValue(done ? "Done" : "")
    }
}

/// A reminder and its frame in the grid.
struct ReminderPlacement {
    let reminder: ReminderItem
    let rect: CGRect
}

/// The "+N" at the end of a group of reminders at one time.
struct ReminderMore: Identifiable, Equatable {
    let id: String
    let text: String
    let rect: CGRect
    /// Build 6D.2: every reminder of the group, shown or not, in time order.
    var reminders: [ReminderItem] = []
    /// The group's row across its day: where the list unfolds.
    var groupRect: CGRect = .zero
}

/// "+8" or "10 reminders", in the look of a reminder row. A small arrow
/// says it unfolds (build 6D.2).
struct MacReminderMoreChip: View {
    let text: String
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 5, style: .continuous)
        HStack(spacing: 3) {
            Text(text)
                .font(.system(size: 11, weight: .semibold).monospacedDigit())
                .lineLimit(1)
            Image(systemName: "chevron.down")
                .font(.system(size: 7.5, weight: .bold))
        }
        .foregroundStyle(MacReminderLook.secondary(scheme))
        .padding(.horizontal, 6)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(shape.fill(MacReminderLook.fill(scheme)))
        .overlay(shape.strokeBorder(MacReminderLook.edge(scheme), lineWidth: 0.5))
    }
}

/// Build 6D.2 (Anton 14:03: "появление кольца должно быть как glow эффект
/// плавно"): a soft sage light around the circle, in place of the ring.
struct TickGlow: View {
    /// The circle's size it lights up.
    var size: CGFloat = MacReminderLook.circleSize
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let sage = MacReminderLook.tick(scheme)
        // Build 6R (Anton 2026-11-30 12:42): with `.plusLighter` the glow
        // mixed with what lies behind the window, and the menu bar window's
        // glass turned see-through while it showed. Plain blending, a little
        // stronger in dark appearance to keep the same light.
        ZStack {
            Circle()
                .fill(sage.opacity(scheme == .dark ? 0.7 : 0.32))
                .frame(width: size + 10, height: size + 10)
                .blur(radius: 5)
            Circle()
                .strokeBorder(sage.opacity(scheme == .dark ? 0.75 : 0.5), lineWidth: 1)
                .frame(width: size + 4, height: size + 4)
                .blur(radius: 0.7)
        }
        .frame(width: size + 22, height: size + 22)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// "Mark as done" next to the circle under the pointer, with the glow on
/// the circle. Both fade in and out. Reads the pointer, so only this layer
/// follows the mouse.
struct ReminderHoverLayer: View {
    let pointer: GridPointer

    static let tipFill = HoldsPalette.adaptive(dark: HoldsPalette.rgb(48, 49, 54), light: HoldsPalette.rgb(255, 255, 255))

    private var region: ReminderRegion? {
        if case .reminder(let region, true)? = pointer.target { return region }
        return nil
    }

    var body: some View {
        let region = self.region
        ZStack(alignment: .topLeading) {
            if let region {
                TickGlow()
                    .position(MacReminderLook.circleCenter(in: region.rect))
                    .id("glow|\(region.reminder.id)")
                    .transition(.opacity)
                Text("Mark as done")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.primary)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    // Build 6R: a plain fill; a material here is a second
                    // see-through layer on the window's glass.
                    .background(RoundedRectangle(cornerRadius: 5).fill(Self.tipFill))
                    .overlay(RoundedRectangle(cornerRadius: 5).stroke(Color.primary.opacity(0.12), lineWidth: 0.5))
                    .shadow(color: .black.opacity(0.2), radius: 4, y: 2)
                    .fixedSize()
                    .offset(x: region.rect.minX, y: region.rect.maxY + 4)
                    .id("tip|\(region.reminder.id)")
                    .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .animation(.easeOut(duration: 0.18), value: region?.reminder.id)
    }
}

// MARK: The list that unfolds from "+N" (build 6D.2)

/// An unfolded group: its day, its reminders and the row it opens from.
struct MacFold: Equatable {
    let day: Date
    let ids: [String]
    let due: Date
    /// The group's row across its day, in the grid's coordinates.
    let anchor: CGRect
}

/// The list of every reminder at one time, grown down from "+N" over the
/// events, without moving them (mockup S6d2Reminders, 2). The circle ticks,
/// with the same glow as in the grid; a click on the title opens the card;
/// the head, Esc or a click elsewhere folds it. One hover and one click
/// handler for the whole list, as for the grid.
struct MacReminderFold: View {
    let fold: MacFold
    /// The group's reminders still there, in time order.
    let reminders: [ReminderItem]
    let ticked: Set<String>
    /// Where the list may lie, in the grid's coordinates.
    let bounds: CGRect
    let pointer: GridPointer
    /// A reminder's card is open: Esc closes the card first.
    let cardOpen: Bool
    let onTick: (ReminderItem) -> Void
    /// The reminder and its row's frame in the grid.
    let onOpen: (ReminderItem, CGRect) -> Void
    let onClose: () -> Void
    @Environment(\.colorScheme) private var scheme
    @State private var revealed = false
    @State private var hover: Hover?

    private struct Hover: Equatable {
        let row: Int
        let onCircle: Bool
    }

    static let head: CGFloat = 24
    static let row: CGFloat = 24
    static let pad: CGFloat = 4
    static let minWidth: CGFloat = 220
    static let maxWidth: CGFloat = 320
    private static let rowsTop = pad + head + 0.5

    var body: some View {
        let width = min(max(fold.anchor.width, Self.minWidth), Self.maxWidth, max(bounds.width, Self.minWidth))
        let x = max(min(fold.anchor.minX, bounds.maxX - width), bounds.minX)
        let full = Self.rowsTop + Self.row * CGFloat(reminders.count) + Self.pad
        let y = max(min(fold.anchor.minY, bounds.maxY - full), bounds.minY)
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 4) {
                Text(ReminderText.groupHead(fold.due, count: reminders.count))
                    .font(.system(size: 11, weight: .semibold).monospacedDigit())
                    .foregroundStyle(MacReminderLook.text(scheme))
                Spacer(minLength: 0)
                Image(systemName: "chevron.up")
                    .font(.system(size: 8.5, weight: .bold))
                    .foregroundStyle(MacReminderLook.secondary(scheme))
            }
            .padding(.horizontal, MacReminderLook.rowPadding)
            .frame(height: Self.head)
            Rectangle()
                .fill(Color.primary.opacity(0.1))
                .frame(height: 0.5)
                .padding(.horizontal, MacReminderLook.rowPadding)
            ForEach(Array(reminders.enumerated()), id: \.element.id) { index, reminder in
                let done = ticked.contains(reminder.id)
                HStack(spacing: 6) {
                    MacTickMark(done: done)
                    Text(reminder.title.isEmpty ? "(No title)" : reminder.title)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(done ? MacReminderLook.secondary(scheme) : MacReminderLook.text(scheme))
                        .lineLimit(1)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, MacReminderLook.rowPadding)
                .frame(height: Self.row)
                .background(
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(Color.primary.opacity(hover == Hover(row: index, onCircle: false) ? 0.07 : 0))
                )
                .opacity(done ? 0.75 : 1)
            }
        }
        .padding(.horizontal, Self.pad)
        .padding(.top, Self.pad)
        .frame(width: width, height: revealed ? full : MacReminderLook.rowHeight + 2, alignment: .top)
        .clipShape(shape)
        .background {
            shape.fill(DetailsCardShape.fill(scheme))
                .shadow(color: .black.opacity(scheme == .dark ? 0.5 : 0.18), radius: 14, y: 6)
        }
        .overlay(shape.strokeBorder(scheme == .dark ? Color.white.opacity(0.2) : Color.black.opacity(0.12),
                                    lineWidth: 0.5))
        .overlay(alignment: .topLeading) {
            ZStack(alignment: .topLeading) {
                if let hover, hover.onCircle, revealed {
                    TickGlow()
                        .position(x: Self.pad + MacReminderLook.rowPadding + MacReminderLook.circleSize / 2,
                                  y: Self.rowsTop + Self.row * CGFloat(hover.row) + Self.row / 2)
                        .id(hover.row)
                        .transition(.opacity)
                }
            }
            .frame(width: width, height: full, alignment: .topLeading)
            .animation(.easeOut(duration: 0.18), value: hover)
            .allowsHitTesting(false)
        }
        .contentShape(shape)
        .onContinuousHover { phase in
            // The grid under the list no longer sees the pointer: its glow goes.
            if pointer.target != nil { pointer.target = nil }
            switch phase {
            case .active(let location): hover = hit(location)
            case .ended: hover = nil
            }
        }
        .gesture(
            SpatialTapGesture().onEnded { value in
                let location = value.location
                guard location.y >= Self.rowsTop else {
                    onClose()
                    return
                }
                guard let spot = hit(location), reminders.indices.contains(spot.row) else { return }
                let reminder = reminders[spot.row]
                if spot.onCircle {
                    onTick(reminder)
                } else {
                    let top = y + Self.rowsTop + Self.row * CGFloat(spot.row)
                    onOpen(reminder, CGRect(x: x + Self.pad, y: top, width: width - 2 * Self.pad, height: Self.row))
                }
            }
        )
        // Esc folds it, unless a card is open: that one closes first.
        .overlay {
            Button("") { onClose() }
                .keyboardShortcut(.cancelAction)
                .disabled(cardOpen)
                .frame(width: 0, height: 0)
                .opacity(0)
                .accessibilityHidden(true)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(ReminderText.groupHead(fold.due, count: reminders.count))
        .offset(x: x, y: y)
        .transition(.opacity)
        .onAppear {
            withAnimation(.easeOut(duration: 0.25)) { revealed = true }
        }
    }

    private func hit(_ location: CGPoint) -> Hover? {
        guard location.y >= Self.rowsTop else { return nil }
        let row = Int((location.y - Self.rowsTop) / Self.row)
        guard reminders.indices.contains(row) else { return nil }
        return Hover(row: row, onCircle: location.x < Self.pad + MacReminderLook.tickZone)
    }
}

// MARK: The reminder's card (build 6D.2)

/// What the iPhone's reminder sheet shows, in the card a plan gets: the
/// title with its circle, Due, List, the same note, Mark as done.
struct ReminderCard: View {
    let model: AppModel
    let reminder: ReminderItem
    @Environment(\.colorScheme) private var scheme

    static let width: CGFloat = 280

    private var done: Bool { model.tickedReminders.contains(reminder.id) }

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack(alignment: .firstTextBaseline, spacing: 9) {
                Button { model.tickReminder(reminder) } label: {
                    MacTickMark(done: done, size: 14)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(done ? "Mark as not done" : "Mark as done")
                Text(reminder.title.isEmpty ? "(No title)" : reminder.title)
                    .font(.system(size: 15, weight: .semibold))
                    .tracking(-0.15)
                    .foregroundStyle(done ? .secondary : .primary)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                Spacer(minLength: 0)
            }
            VStack(alignment: .leading, spacing: 8) {
                row("Due", ReminderText.due(reminder.due))
                if !reminder.listTitle.isEmpty {
                    row("List", reminder.listTitle)
                }
            }
            Text("Only you see reminders. Holds never blocks time for them.")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            Rectangle()
                .fill(Color.primary.opacity(0.1))
                .frame(height: 0.5)
            HStack(spacing: 6) {
                Button { model.tickReminder(reminder) } label: {
                    Label("Mark as done", systemImage: done ? "checkmark.circle.fill" : "checkmark.circle")
                }
                .buttonStyle(HoldsButtonStyle(prominent: true, fill: false, compact: true))
                Spacer(minLength: 0)
                Button("Open Reminders") {
                    model.openRemindersApp()
                    close()
                }
                .buttonStyle(HoldsButtonStyle(fill: false, compact: true))
            }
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
        .overlay {
            Button("") { close() }
                .keyboardShortcut(.cancelAction)
                .frame(width: 0, height: 0)
                .opacity(0)
                .accessibilityHidden(true)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Reminder")
    }

    private func row(_ label: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(label)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .frame(width: 62, alignment: .leading)
            Text(value)
                .font(.system(size: 12.5))
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func close() {
        withAnimation(.easeOut(duration: 0.15)) { model.closeDetails() }
    }
}

/// The reminder's card next to its row, with the arrow, placed like a
/// plan's card (`DetailsPopover`).
struct ReminderPopover: View {
    let model: AppModel
    let reminder: ReminderItem
    let anchor: CGRect
    let bounds: CGRect
    @Environment(\.colorScheme) private var scheme
    @State private var size = CGSize(width: ReminderCard.width, height: 190)

    var body: some View {
        let placement = CardPlacement.beside(anchor: anchor, size: size, bounds: bounds)
        ReminderCard(model: model, reminder: reminder)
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
            .contentShape(RoundedRectangle(cornerRadius: 12))
            .onTapGesture {}
            .offset(x: placement.origin.x, y: placement.origin.y)
            .transition(.opacity.combined(with: .scale(scale: 0.97,
                                                        anchor: placement.side == .left ? .trailing : .leading)))
            .id("reminder|\(reminder.id)")
    }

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

/// The menu bar: the reminder's card inside the panel over the dimmed day,
/// as a plan's card there (`MenuBarDetails`).
struct MenuBarReminderCard: View {
    let model: AppModel
    let reminder: ReminderItem
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        ZStack(alignment: .top) {
            Color.black.opacity(scheme == .dark ? 0.22 : 0.12)
                .contentShape(Rectangle())
                .onTapGesture { withAnimation(.easeOut(duration: 0.15)) { model.closeDetails() } }
            ReminderCard(model: model, reminder: reminder)
                .shadow(color: .black.opacity(scheme == .dark ? 0.55 : 0.2), radius: 22, y: 9)
                .contentShape(RoundedRectangle(cornerRadius: 12))
                .onTapGesture {}
                .padding(.top, 84)
        }
        .transition(.opacity)
    }
}

/// The legend's new item: the circle and "Reminder".
struct ReminderLegendItem: View {
    var body: some View {
        HStack(spacing: 5) {
            MacTickMark(done: false, size: 9)
            Text("Reminder")
        }
    }
}
