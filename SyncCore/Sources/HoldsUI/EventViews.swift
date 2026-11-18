import SwiftUI
import SyncCore

/// The red line at the current time, moved once a minute.
public struct NowLine: View {
    let dayStart: Date
    let hourHeight: CGFloat
    let leading: CGFloat

    public init(dayStart: Date, hourHeight: CGFloat, leading: CGFloat) {
        self.dayStart = dayStart
        self.hourHeight = hourHeight
        self.leading = leading
    }

    public var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { context in
            let y = CGFloat(context.date.timeIntervalSince(dayStart) / 3600) * hourHeight
            ZStack(alignment: .leading) {
                Rectangle().fill(HoldsPalette.nowRed).frame(height: 1)
                Circle().fill(HoldsPalette.nowRed).frame(width: 7, height: 7).offset(x: -3)
            }
            .padding(.leading, leading)
            .offset(y: y - 1)
        }
    }
}

/// One event in a day grid: matte card with a bar on the left, or a dashed
/// outline for a plan that is not blocked yet or is being moved.
public struct EventBox: View {
    public enum Appearance: Sendable { case normal, ghost, lifted, moving }

    let item: DayItem
    let height: CGFloat
    var appearance: Appearance
    var isSelected: Bool
    /// Text and symbol size: 1 on the Mac, larger on iPhone so a finger and an
    /// eye at arm's length can use it. The small and tiny layouts scale with it.
    var scale: CGFloat

    public init(item: DayItem, height: CGFloat, appearance: Appearance = .normal, isSelected: Bool = false,
                scale: CGFloat = 1) {
        self.item = item
        self.height = height
        self.appearance = appearance
        self.isSelected = isSelected
        self.scale = scale
    }
    @Environment(\.colorScheme) private var scheme

    /// A past plan that never got a block: drawn calmly, without the dashed
    /// "not blocked yet" outline, because Holds will not block it any more.
    private var isPastPending: Bool {
        item.kind == .personal(.pending) && item.isPast()
    }

    private var tint: HoldsPalette.Tint {
        if isPastPending { return HoldsPalette.hold(scheme) }
        switch item.kind {
        case .work: return HoldsPalette.work(scheme)
        case .personal(.notBlocked): return HoldsPalette.muted(scheme)
        case .personal: return HoldsPalette.hold(scheme)
        }
    }

    /// Drawn as a dashed outline instead of a filled card.
    private var isOutline: Bool {
        switch appearance {
        case .ghost, .moving: return true
        case .lifted: return false
        case .normal: return item.kind == .personal(.pending) && !isPastPending
        }
    }

    private var symbol: (name: String, color: Color?)? {
        if appearance == .moving { return ("clock", HoldsPalette.amber) }
        if appearance == .ghost || isPastPending { return nil }
        switch item.kind {
        case .personal(.blocked): return ("lock.fill", nil)
        case .personal(.pending): return ("clock", HoldsPalette.amber)
        case .personal(.notBlocked): return ("minus.circle", nil)
        case .work: return nil
        }
    }

    private var status: String {
        switch item.kind {
        case .work: return "Work"
        case .personal(.blocked): return "Blocked at work"
        case .personal(.pending): return "Not blocked yet"
        case .personal(.notBlocked): return "Not blocked by a rule"
        }
    }

    private var timeRange: String {
        let start = item.interval.start.formatted(date: .omitted, time: .shortened)
        let end = item.interval.end.formatted(date: .omitted, time: .shortened)
        return "\(start) to \(end)"
    }

    public var body: some View {
        let tint = self.tint
        let title = item.title.isEmpty ? "(No title)" : item.title
        let small = height < 30 * scale
        let tiny = height < 15 * scale
        let detail: String? = {
            switch appearance {
            case .ghost, .lifted: return nil
            case .moving: return "Moving here"
            case .normal: return item.kind == .personal(.pending) && !isPastPending ? status : timeRange
            }
        }()
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: tiny ? 2 : 4) {
                if let symbol {
                    Image(systemName: symbol.name)
                        .font(.system(size: (tiny ? 6.5 : 8.5) * scale, weight: .semibold))
                        .foregroundStyle(symbol.color ?? tint.title.opacity(0.85))
                }
                Text(title)
                    .font(.system(size: (tiny ? 8.5 : 11.5) * scale, weight: .semibold))
                    .kerning(-0.1)
                    .foregroundStyle(tint.title)
                    .lineLimit(1)
            }
            if !small, let detail {
                Text(detail)
                    .font(.system(size: 10.5 * scale))
                    .foregroundStyle(tint.detail)
                    .lineLimit(1)
            }
        }
        .padding(.leading, 10)
        .padding(.trailing, 6)
        .padding(.vertical, tiny ? 0 : (small ? 1 : 3))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .opacity(appearance == .ghost ? 0.45 : (isPastPending ? 0.7 : 1))
        .background {
            if !isOutline {
                LinearGradient(colors: [tint.top, tint.bottom], startPoint: .top, endPoint: .bottom)
                if appearance == .lifted {
                    tint.top.opacity(0.6)
                }
                if isSelected {
                    // A touch deeper, like a selected event in Calendar.
                    tint.bar.opacity(scheme == .dark ? 0.28 : 0.22)
                }
            }
        }
        .overlay(alignment: .leading) {
            if !isOutline {
                RoundedRectangle(cornerRadius: 1.5)
                    .fill(tint.bar)
                    .frame(width: 3)
                    .padding(.vertical, 2.5)
                    .padding(.leading, 2.5)
            }
        }
        .overlay {
            if isOutline {
                RoundedRectangle(cornerRadius: 5)
                    .stroke(tint.bar.opacity(appearance == .ghost ? 0.4 : 0.75),
                            style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 5))
        .overlay {
            if isSelected {
                RoundedRectangle(cornerRadius: 5).stroke(tint.bar.opacity(0.9), lineWidth: 1)
            }
        }
        .shadow(color: .black.opacity(appearance == .lifted ? 0.35 : 0), radius: 8, y: 4)
    }
}

/// An all-day event as a small capsule above the grid.
public struct AllDayChip: View {
    let item: DayItem

    public init(item: DayItem) {
        self.item = item
    }
    @Environment(\.colorScheme) private var scheme

    public var body: some View {
        let tint: HoldsPalette.Tint = item.kind == .work ? HoldsPalette.work(scheme) : HoldsPalette.hold(scheme)
        Text(item.title.isEmpty ? "(No title)" : item.title)
            .font(.system(size: 10.5, weight: .medium))
            .foregroundStyle(tint.title)
            .lineLimit(1)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(
                LinearGradient(colors: [tint.top, tint.bottom], startPoint: .top, endPoint: .bottom),
                in: Capsule()
            )
            .help("All day")
    }
}
