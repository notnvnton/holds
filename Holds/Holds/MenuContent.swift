import AppKit
import CalendarBridge
import SwiftUI
import SyncCore

/// The window that opens from the menu bar icon: the day at a glance.
struct MenuContent: View {
    let model: AppModel
    @Environment(\.openSettings) private var openSettings
    @State private var showActivity = false
    @Environment(\.colorScheme) private var scheme
    /// Which way the last day change went, so the new day slides in from that side.
    @State private var forward = true
    @State private var swipeMonitor: Any?
    @State private var swipeX: CGFloat = 0
    @State private var swipeY: CGFloat = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
                .zIndex(1)
            notice
            if model.isConfigured {
                if showActivity {
                    activity
                } else {
                    dayBar
                    ZStack {
                        VStack(alignment: .leading, spacing: 10) {
                            summary
                            DayTimeline(model: model)
                                .overlay(alignment: .bottomTrailing) {
                                    if let move = model.pendingMove {
                                        UndoPill(move: move) {
                                            withAnimation(.easeOut(duration: 0.15)) { model.undoMove() }
                                        }
                                        .padding(8)
                                        .transition(.opacity.combined(with: .move(edge: .bottom)))
                                    }
                                }
                                .overlay {
                                    if let question = model.seriesQuestion {
                                        ZStack {
                                            Color.black.opacity(scheme == .dark ? 0.45 : 0.25)
                                            SeriesCard(question: question) { answer in
                                                withAnimation(.easeOut(duration: 0.15)) {
                                                    model.answerSeries(futureEvents: answer)
                                                }
                                            }
                                        }
                                        .clipShape(RoundedRectangle(cornerRadius: 8))
                                        .transition(.opacity)
                                    }
                                }
                                .animation(.easeOut(duration: 0.18), value: model.pendingMove)
                                .animation(.easeOut(duration: 0.15), value: model.seriesQuestion)
                        }
                        .id(model.selectedDay)
                        .transition(.push(from: forward ? .trailing : .leading))
                    }
                    .clipped()
                    legend
                }
            }
            Divider()
            footer
        }
        .padding(14)
        .frame(width: 340)
        .onAppear {
            model.reloadDay()
            startSwipeMonitor()
        }
        .onDisappear { stopSwipeMonitor() }
    }

    // MARK: Changing days

    private func go(by days: Int) {
        forward = days > 0
        withAnimation(.easeInOut(duration: 0.22)) { model.shiftDay(by: days) }
    }

    private func goToday() {
        forward = Date() > model.selectedDay
        withAnimation(.easeInOut(duration: 0.22)) { model.showDay(Date()) }
    }

    /// Two-finger swipe on the trackpad: left for the next day, right for the
    /// previous one, like Calendar. Vertical scrolling in the grid still works.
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
        guard model.isConfigured, !showActivity else { return }
        // Ignore the glide after the fingers leave the trackpad: one swipe, one day.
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

    // MARK: Header

    private var header: some View {
        HStack {
            Text("Holds")
                .font(.system(size: 13, weight: .bold))
                .kerning(-0.1)
            Spacer()
            CircleIconButton(systemImage: "calendar", label: "Open the main Calendar app") {
                model.openCalendarApp()
            }
            StatusIcon(state: statusState)
        }
    }

    private var statusState: StatusIcon.Kind {
        guard model.access == .granted else { return .problem("No access to calendars") }
        guard let engine = model.engine else { return .setUp }
        if engine.isPaused { return .paused }
        if engine.isPassing { return .updating }
        if let error = engine.lastError { return .problem(error) }
        if let count = engine.heldBackDeletes {
            return .problem("Held back \(count) deletions. That many at once looks like a mistake.")
        }
        return .upToDate(lastCheckedText)
    }

    private var lastCheckedText: String {
        guard let last = model.engine?.lastPassAt else { return "Not checked yet" }
        return "Last checked at " + last.formatted(date: .omitted, time: .shortened)
    }

    // MARK: Notices

    @ViewBuilder
    private var notice: some View {
        switch model.access {
        case .unknown:
            Text("Checking calendar access…").font(.callout)
        case .denied:
            VStack(alignment: .leading, spacing: 6) {
                Text("Holds needs access to your calendars.").font(.callout)
                Button("Open Privacy Settings") { model.openPrivacySettings() }
            }
        case .granted:
            if model.engine == nil {
                Text("Choose a work calendar and at least one personal calendar in Settings.")
                    .font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
            } else if let engine = model.engine {
                if !model.isTestTarget {
                    Text("Dry run: until Holds replaces your n8n sync, it writes only to a calendar named “\(AppModel.testCalendarTitle)”.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if let message = model.moveMessage {
                Text(message).font(.caption).foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let error = model.dayError {
                Text("Couldn't read the day: \(error)").font(.caption).foregroundStyle(.red)
            }
        }
    }

    // MARK: Day

    private var dayBar: some View {
        HStack(spacing: 6) {
            Button { go(by: -1) } label: {
                Image(systemName: "chevron.left").font(.system(size: 10, weight: .semibold)).frame(width: 22)
            }
            .accessibilityLabel("Previous day")
            Text(model.selectedDay, format: .dateTime.weekday(.abbreviated).day().month(.abbreviated))
                .font(.subheadline.weight(.semibold))
            Button { go(by: 1) } label: {
                Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)).frame(width: 22)
            }
            .accessibilityLabel("Next day")
            Spacer()
            Button("Today") { goToday() }
                .disabled(model.isShowingToday)
        }
        .buttonStyle(HoldsButtonStyle(fill: false, compact: true))
    }

    private var summary: some View {
        let items = model.dayItems
        let blocked = items.filter { $0.kind == .personal(.blocked) }.count
        let pending = items.filter { $0.kind == .personal(.pending) }.count
        let meetings = items.filter { $0.kind == .work && !$0.isAllDay }.count
        var parts: [String] = []
        if blocked > 0 { parts.append(Self.count(blocked, "plan", "plans") + " blocked at work") }
        if pending > 0 { parts.append(Self.count(pending, "plan", "plans") + " not blocked yet") }
        if meetings > 0 { parts.append(Self.count(meetings, "meeting", "meetings")) }
        let text = parts.isEmpty ? "Nothing planned" : parts.joined(separator: " · ")
        return Text(text)
            .font(.caption)
            .foregroundStyle(.secondary)
    }

    private static func count(_ n: Int, _ one: String, _ many: String) -> String {
        "\(n) \(n == 1 ? one : many)"
    }

    private var legend: some View {
        HStack(spacing: 10) {
            legendItem(HoldsPalette.hold(scheme), dashed: false, "Blocked at work")
            legendItem(HoldsPalette.work(scheme), dashed: false, "Work")
            legendItem(HoldsPalette.hold(scheme), dashed: true, "Not blocked yet")
        }
        .font(.caption2)
        .foregroundStyle(.secondary)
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

    // MARK: Activity

    private var activity: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Recent activity").font(.caption).foregroundStyle(.secondary)
            ScrollView {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(Array((model.engine?.log ?? []).suffix(30).reversed())) { entry in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text(entry.date, format: .dateTime.hour().minute())
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                            Text(entry.text)
                        }
                        .font(.caption)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(height: 340)
            Button("Quit Holds") { NSApp.terminate(nil) }
                .buttonStyle(HoldsButtonStyle(fill: false, compact: true))
        }
    }

    // MARK: Footer

    private var footer: some View {
        HStack(spacing: 6) {
            Button("Sync now") { model.engine?.syncNow() }
                .disabled(model.engine == nil || model.isPaused)
            Button(model.isPaused ? "Resume" : "Pause") { model.setPaused(!model.isPaused) }
                .disabled(model.engine == nil)
            Spacer()
            Button(showActivity ? "Day" : "Activity") { showActivity.toggle() }
                .disabled(!model.isConfigured)
            Button("Settings…") {
                NSApp.activate()
                openSettings()
            }
        }
        .buttonStyle(HoldsButtonStyle(fill: false, compact: true))
    }
}
