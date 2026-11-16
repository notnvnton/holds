import AppKit
import HoldsUI
import SwiftUI
import SyncCore

/// The big window: Day, 3 Days or Week on the same grid as the menu bar,
/// with the same moves, new plans, edits, deletes and undo.
struct CalendarWindow: View {
    let model: AppModel
    @Environment(\.colorScheme) private var scheme
    /// Which way the last change went, so the new days slide in from that side.
    @State private var forward = true
    @State private var swipeMonitor: Any?
    @State private var swipeX: CGFloat = 0
    @State private var swipeY: CGFloat = 0
    @State private var hostWindow: NSWindow?

    private let metrics = GridMetrics()
    private let sidePadding: CGFloat = 12

    var body: some View {
        VStack(spacing: 0) {
            toolbar
            Divider()
            if model.isConfigured {
                ZStack {
                    VStack(spacing: 0) {
                        dayHeader
                        DayTimeline(
                            model: model,
                            days: model.windowDays,
                            items: model.windowItems,
                            viewportHeight: nil,
                            showsAllDay: false
                        )
                        .padding(.horizontal, sidePadding)
                        .padding(.bottom, 8)
                    }
                    .id(model.windowDays.first)
                    .transition(.push(from: forward ? .trailing : .leading))
                }
                .clipped()
                .overlay(alignment: .bottomTrailing) {
                    if let move = model.pendingMove {
                        UndoPill(move: move) {
                            withAnimation(.easeOut(duration: 0.15)) { model.undoMove() }
                        }
                        .padding(20)
                        .transition(.opacity.combined(with: .move(edge: .bottom)))
                    }
                }
                .overlay {
                    if let question = model.seriesQuestion {
                        ZStack {
                            Color.black.opacity(scheme == .dark ? 0.35 : 0.18)
                            SeriesCard(question: question) { answer in
                                withAnimation(.easeOut(duration: 0.15)) {
                                    model.answerSeries(futureEvents: answer)
                                }
                            }
                        }
                        .transition(.opacity)
                    }
                }
                .animation(.easeOut(duration: 0.18), value: model.pendingMove)
                .animation(.easeOut(duration: 0.15), value: model.seriesQuestion)
                Divider()
                footer
            } else {
                Spacer()
                Text("Choose a work calendar and at least one personal calendar in Settings.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Spacer()
            }
        }
        .overlay {
            if model.isAskingToQuit {
                QuitOverlay(model: model)
            }
        }
        .animation(.easeOut(duration: 0.18), value: model.isAskingToQuit)
        .frame(minWidth: 760, minHeight: 520)
        .background(WindowReader { hostWindow = $0 })
        .onAppear { startSwipeMonitor() }
        .onDisappear { stopSwipeMonitor() }
    }

    // MARK: Toolbar

    private var toolbar: some View {
        HStack(spacing: 12) {
            Text(title)
                .font(.system(size: 15, weight: .bold))
                .kerning(-0.15)
                .lineLimit(1)
                .frame(minWidth: 230, alignment: .leading)
            Spacer(minLength: 8)
            Picker("View", selection: Binding(
                get: { model.windowSpan },
                set: { span in withAnimation(.easeInOut(duration: 0.2)) { model.setWindowSpan(span) } }
            )) {
                ForEach(WindowSpan.allCases) { span in
                    Text(span.rawValue).tag(span)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            Spacer(minLength: 8)
            HStack(spacing: 6) {
                Button { go(by: -1) } label: {
                    Image(systemName: "chevron.left").font(.system(size: 10, weight: .semibold)).frame(width: 18)
                }
                .accessibilityLabel("Previous")
                Button("Today") { goToday() }
                    .disabled(model.windowShowsToday)
                Button { go(by: 1) } label: {
                    Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)).frame(width: 18)
                }
                .accessibilityLabel("Next")
            }
            .buttonStyle(HoldsButtonStyle(fill: false, compact: true))
            Rectangle().fill(Color.primary.opacity(0.12)).frame(width: 1, height: 18)
            StatusIcon(state: model.statusKind)
        }
        .padding(.horizontal, 16)
        .frame(height: 46)
    }

    private var title: String {
        let days = model.windowDays
        guard let first = days.first, let last = days.last else { return "" }
        if days.count == 1 {
            return first.formatted(.dateTime.weekday(.wide).day().month(.wide).year())
        }
        let calendar = Calendar.current
        if calendar.isDate(first, equalTo: last, toGranularity: .month) {
            return "\(calendar.component(.day, from: first)) – "
                + last.formatted(.dateTime.day().month(.wide).year())
        }
        if calendar.isDate(first, equalTo: last, toGranularity: .year) {
            return first.formatted(.dateTime.day().month(.abbreviated)) + " – "
                + last.formatted(.dateTime.day().month(.abbreviated).year())
        }
        return first.formatted(.dateTime.day().month(.abbreviated).year()) + " – "
            + last.formatted(.dateTime.day().month(.abbreviated).year())
    }

    // MARK: Day header

    /// Weekday and date over each column, then that day's all-day events.
    /// Clicking a day in 3 Days or Week opens it as a single day.
    private var dayHeader: some View {
        let days = model.windowDays
        let hasAllDay = days.contains { day in (model.windowItems[day] ?? []).contains(where: \.isAllDay) }
        return VStack(spacing: 0) {
            HStack(spacing: 0) {
                Color.clear.frame(width: metrics.labelWidth + metrics.gap)
                ForEach(days, id: \.self) { day in
                    DayHeaderCell(day: day, isSingle: days.count == 1) {
                        guard days.count > 1 else { return }
                        forward = true
                        withAnimation(.easeInOut(duration: 0.22)) { model.showWindowDay(day, span: .day) }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .frame(height: 38)
            if hasAllDay {
                HStack(alignment: .top, spacing: 0) {
                    Text("all-day")
                        .font(.system(size: 9.5))
                        .foregroundStyle(.tertiary)
                        .frame(width: metrics.labelWidth, alignment: .trailing)
                        .padding(.trailing, metrics.gap)
                    ForEach(days, id: \.self) { day in
                        VStack(alignment: .leading, spacing: 2) {
                            ForEach(Array((model.windowItems[day] ?? []).filter(\.isAllDay).enumerated()), id: \.offset) { _, item in
                                AllDayChip(item: item)
                            }
                        }
                        .padding(.leading, 4)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .padding(.vertical, 4)
            }
        }
        .padding(.horizontal, sidePadding)
        .padding(.bottom, 4)
    }

    // MARK: Footer

    private var footer: some View {
        HStack(spacing: 14) {
            legendItem(HoldsPalette.hold(scheme), dashed: false, "Personal, blocked at work")
            legendItem(HoldsPalette.work(scheme), dashed: false, "Work")
            legendItem(HoldsPalette.hold(scheme), dashed: true, "Not blocked yet")
            if let message = model.moveMessage ?? model.windowError {
                Text(message)
                    .foregroundStyle(HoldsPalette.deleteRed)
                    .lineLimit(1)
            }
            Spacer()
            Text(summary)
        }
        .font(.system(size: 11))
        .foregroundStyle(.secondary)
        .padding(.horizontal, 16)
        .frame(height: 30)
    }

    private var summary: String {
        let items = model.windowDays.flatMap { model.windowItems[$0] ?? [] }
        let blocked = items.filter { $0.kind == .personal(.blocked) }.count
        let pending = items.filter { $0.kind == .personal(.pending) }.count
        var parts: [String] = []
        if blocked > 0 { parts.append("\(blocked) \(blocked == 1 ? "plan" : "plans") blocked") }
        if pending > 0 { parts.append("\(pending) not blocked yet") }
        return parts.isEmpty ? "Nothing planned" : parts.joined(separator: " · ")
    }

    private func legendItem(_ tint: HoldsPalette.Tint, dashed: Bool, _ text: String) -> some View {
        HStack(spacing: 5) {
            RoundedRectangle(cornerRadius: 2.5)
                .fill(dashed
                    ? AnyShapeStyle(Color.clear)
                    : AnyShapeStyle(LinearGradient(colors: [tint.top, tint.bottom], startPoint: .top, endPoint: .bottom)))
                .overlay(
                    RoundedRectangle(cornerRadius: 2.5)
                        .stroke(tint.bar.opacity(dashed ? 0.75 : 0.6),
                                style: StrokeStyle(lineWidth: dashed ? 1 : 0.5, dash: dashed ? [2, 2] : []))
                )
                .frame(width: 9, height: 9)
            Text(text)
        }
    }

    // MARK: Changing days

    private func go(by steps: Int) {
        forward = steps > 0
        withAnimation(.easeInOut(duration: 0.22)) { model.shiftWindow(by: steps) }
    }

    private func goToday() {
        forward = Date() > (model.windowDays.first ?? Date())
        withAnimation(.easeInOut(duration: 0.22)) { model.showWindowDay(Date()) }
    }

    /// Two-finger swipe, only inside this window: left for later, right for earlier.
    private func startSwipeMonitor() {
        guard swipeMonitor == nil else { return }
        swipeMonitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { event in
            MainActor.assumeIsolated { handleScroll(event) }
            return event
        }
    }

    private func stopSwipeMonitor() {
        if let swipeMonitor { NSEvent.removeMonitor(swipeMonitor) }
        swipeMonitor = nil
    }

    private func handleScroll(_ event: NSEvent) {
        guard model.isConfigured, let hostWindow, event.window === hostWindow else { return }
        guard event.momentumPhase.isEmpty else { return }
        switch event.phase {
        case .began:
            swipeX = 0
            swipeY = 0
        case .changed:
            swipeX += event.scrollingDeltaX
            swipeY += event.scrollingDeltaY
        case .ended:
            let x = swipeX
            let y = swipeY
            swipeX = 0
            swipeY = 0
            guard abs(x) > 40, abs(x) > abs(y) * 1.5 else { return }
            go(by: x < 0 ? 1 : -1)
        case .cancelled:
            swipeX = 0
            swipeY = 0
        default:
            break
        }
    }
}

private struct DayHeaderCell: View {
    let day: Date
    let isSingle: Bool
    let onOpen: () -> Void
    @State private var hovering = false

    var body: some View {
        let today = Calendar.current.isDateInToday(day)
        HStack(spacing: 6) {
            Text(day, format: .dateTime.weekday(isSingle ? .wide : .abbreviated))
                .font(.system(size: 13))
                .foregroundStyle(today ? .primary : .secondary)
            Text(day, format: .dateTime.day())
                .font(.system(size: 13, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(today ? Color.white : Color.primary)
                .frame(minWidth: 24, minHeight: 24)
                .background {
                    if today {
                        Circle().fill(LinearGradient(
                            colors: [HoldsPalette.rgb(111, 168, 153), HoldsPalette.rgb(84, 138, 125)],
                            startPoint: .top, endPoint: .bottom))
                    }
                }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 3)
        .background(
            RoundedRectangle(cornerRadius: 6)
                .fill(Color.primary.opacity(hovering && !isSingle ? 0.06 : 0))
        )
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture(perform: onOpen)
        .accessibilityAddTraits(isSingle ? [] : .isButton)
        .animation(.easeOut(duration: 0.12), value: hovering)
    }
}

/// "Quit Holds?" over a dimmed window, shared by the big window and the menu bar.
struct QuitOverlay: View {
    let model: AppModel
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        ZStack {
            Color.black.opacity(scheme == .dark ? 0.4 : 0.22)
            QuitCard(onQuit: { model.confirmQuit() }, onCancel: {
                withAnimation(.easeOut(duration: 0.18)) { model.cancelQuit() }
            })
            .transition(.opacity.combined(with: .scale(scale: 0.97)))
        }
        .transition(.opacity)
    }
}

/// Reports the window a view lives in, so event monitors can ignore other windows.
struct WindowReader: NSViewRepresentable {
    let onWindow: (NSWindow?) -> Void

    func makeNSView(context: Context) -> ReaderView {
        let view = ReaderView()
        view.onWindow = onWindow
        return view
    }

    func updateNSView(_ nsView: ReaderView, context: Context) {}

    final class ReaderView: NSView {
        var onWindow: ((NSWindow?) -> Void)?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            let window = self.window
            DispatchQueue.main.async { [weak self] in self?.onWindow?(window) }
        }
    }
}
