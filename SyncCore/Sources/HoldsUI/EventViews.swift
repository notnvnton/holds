import SwiftUI
import SyncCore

/// The red line at the current time, moved once a minute. Build 1.0.1: each
/// minute it also checks that `dayStart` is still today and draws nothing
/// otherwise, so every column can carry one and only today's shows.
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
            if let hours = NowPosition.hours(in: dayStart, now: context.date) {
                ZStack(alignment: .leading) {
                    Rectangle().fill(HoldsPalette.nowRed).frame(height: 1)
                    Circle().fill(HoldsPalette.nowRed).frame(width: 7, height: 7).offset(x: -3)
                }
                .padding(.leading, leading)
                .offset(y: CGFloat(hours) * hourHeight - 1)
            }
        }
    }
}

/// One event in a day grid: matte card with a bar on the left, or a dashed
/// outline for a plan that is not blocked yet or is being moved.
public struct EventBox: View {
    public enum Appearance: Sendable { case normal, ghost, lifted, moving }

    /// Sizes of one look. The Mac look follows `scale`; iPhone has its own
    /// sizes from the mockups, which one scale cannot reach.
    public struct Style: Equatable {
        public var titleSize: CGFloat
        public var titleWeight: Font.Weight
        public var titleKerning: CGFloat
        public var detailSize: CGFloat
        public var symbolSize: CGFloat
        /// Below `smallHeight`: the title only. Below `tinyHeight`: a smaller
        /// title with no padding.
        public var smallHeight: CGFloat
        public var tinyHeight: CGFloat
        public var tinyTitleSize: CGFloat
        public var tinySymbolSize: CGFloat
        public var cornerRadius: CGFloat
        public var barWidth: CGFloat
        public var barInset: CGFloat
        public var leading: CGFloat
        public var trailing: CGFloat
        public var top: CGFloat
        public var bottom: CGFloat
        public var smallTop: CGFloat
        public var smallBottom: CGFloat
        /// Outline strength of a plan being moved or deleted.
        public var ghostStroke: Double = 0.4

        public init(titleSize: CGFloat, titleWeight: Font.Weight, titleKerning: CGFloat, detailSize: CGFloat,
                    symbolSize: CGFloat, smallHeight: CGFloat, tinyHeight: CGFloat, tinyTitleSize: CGFloat,
                    tinySymbolSize: CGFloat, cornerRadius: CGFloat, barWidth: CGFloat, barInset: CGFloat,
                    leading: CGFloat, trailing: CGFloat, top: CGFloat, bottom: CGFloat,
                    smallTop: CGFloat, smallBottom: CGFloat) {
            self.titleSize = titleSize
            self.titleWeight = titleWeight
            self.titleKerning = titleKerning
            self.detailSize = detailSize
            self.symbolSize = symbolSize
            self.smallHeight = smallHeight
            self.tinyHeight = tinyHeight
            self.tinyTitleSize = tinyTitleSize
            self.tinySymbolSize = tinySymbolSize
            self.cornerRadius = cornerRadius
            self.barWidth = barWidth
            self.barInset = barInset
            self.leading = leading
            self.trailing = trailing
            self.top = top
            self.bottom = bottom
            self.smallTop = smallTop
            self.smallBottom = smallBottom
        }

        /// The Mac grid, unchanged since build A of stage 3.7.
        public static func mac(scale: CGFloat = 1) -> Style {
            Style(titleSize: 11.5 * scale, titleWeight: .semibold, titleKerning: -0.1, detailSize: 10.5 * scale,
                  symbolSize: 8.5 * scale, smallHeight: 30 * scale, tinyHeight: 15 * scale,
                  tinyTitleSize: 8.5 * scale, tinySymbolSize: 6.5 * scale, cornerRadius: 5, barWidth: 3,
                  barInset: 2.5, leading: 10, trailing: 6, top: 3, bottom: 3, smallTop: 1, smallBottom: 1)
        }

        /// iPhone Day, from the mockup iDay: title 15 medium, time 12.5.
        public static let phoneDay = Style(
            titleSize: 15, titleWeight: .medium, titleKerning: -0.15, detailSize: 12.5, symbolSize: 11,
            smallHeight: 36, tinyHeight: 15, tinyTitleSize: 11, tinySymbolSize: 8, cornerRadius: 7, barWidth: 3.5,
            barInset: 3, leading: 12, trailing: 6, top: 4, bottom: 3, smallTop: 1, smallBottom: 0).ghost(0.75)

        /// iPhone 3 Days, from the mockup i3Days: title 12.5 medium, time 11.
        public static let phoneThreeDays = Style(
            titleSize: 12.5, titleWeight: .medium, titleKerning: -0.125, detailSize: 11, symbolSize: 9,
            smallHeight: 32, tinyHeight: 13, tinyTitleSize: 10, tinySymbolSize: 7, cornerRadius: 7, barWidth: 3.5,
            barInset: 3, leading: 12, trailing: 6, top: 4, bottom: 3, smallTop: 1, smallBottom: 0).ghost(0.75)

        /// The list under the iPhone month, from the mockup iMonth: 14.5 and 12.
        public static let phoneList = Style(
            titleSize: 14.5, titleWeight: .medium, titleKerning: -0.145, detailSize: 12, symbolSize: 10.5,
            smallHeight: 34, tinyHeight: 15, tinyTitleSize: 11, tinySymbolSize: 8, cornerRadius: 7, barWidth: 3.5,
            barInset: 3, leading: 12, trailing: 6, top: 4, bottom: 3, smallTop: 1, smallBottom: 0).ghost(0.75)

        /// The same look with another outline strength for a plan being changed.
        public func ghost(_ stroke: Double) -> Style {
            var copy = self
            copy.ghostStroke = stroke
            return copy
        }
    }

    let item: DayItem
    let height: CGFloat
    var appearance: Appearance
    var isSelected: Bool
    var style: Style

    /// The Mac look: text and symbols grow with `scale`.
    public init(item: DayItem, height: CGFloat, appearance: Appearance = .normal, isSelected: Bool = false,
                scale: CGFloat = 1) {
        self.init(item: item, height: height, appearance: appearance, isSelected: isSelected, style: .mac(scale: scale))
    }

    public init(item: DayItem, height: CGFloat, appearance: Appearance = .normal, isSelected: Bool = false,
                style: Style) {
        self.item = item
        self.height = height
        self.appearance = appearance
        self.isSelected = isSelected
        self.style = style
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

    /// Build 10A.2 (mockup S10cInvites, variant B): an invitation not
    /// answered yet, or answered Maybe, is drawn dashed like a plan that is
    /// not settled; Maybe keeps a faint fill inside the dashes.
    private var openInvite: MyAnswer? {
        guard appearance == .normal, item.kind == .work, let answer = item.myAnswer, answer.isOpen else { return nil }
        return answer
    }

    /// Build 10A.2b (mockup S10fDeclined): an invitation the person said no
    /// to stays in the grid, faint, with the title struck through.
    private var isDeclined: Bool {
        appearance == .normal && item.kind == .work && item.myAnswer == .notGoing
    }

    /// Text of a declined invitation: fainter, still readable (about 5:1).
    private var declinedText: Double { scheme == .dark ? 0.62 : 0.72 }

    /// Drawn as a dashed outline instead of a filled card.
    private var isOutline: Bool {
        switch appearance {
        case .ghost, .moving: return true
        case .lifted: return false
        case .normal: return (item.kind == .personal(.pending) && !isPastPending) || openInvite != nil
        }
    }

    private var symbol: (name: String, color: Color?)? {
        if appearance == .moving { return ("clock", HoldsPalette.amber) }
        if appearance == .ghost || isPastPending { return nil }
        switch item.kind {
        case .personal(.blocked): return ("lock.fill", nil)
        case .personal(.pending): return ("clock", HoldsPalette.amber)
        case .personal(.notBlocked): return ("minus.circle", nil)
        case .personal(.plain), .work: return nil
        }
    }

    private var status: String {
        switch item.kind {
        case .work: return "Work"
        case .personal(.blocked): return "Blocked at work"
        case .personal(.pending): return "Not blocked yet"
        case .personal(.notBlocked): return "Not blocked by a rule"
        case .personal(.plain): return "Personal plan"
        }
    }

    private var timeRange: String { Self.timeText(item) }

    /// "09:30 to 10:00"; an all-day event says "All day", not the
    /// midnight-to-midnight its times would read as.
    static func timeText(_ item: DayItem) -> String {
        item.isAllDay ? "All day" : ClockText.range(item.interval.start, item.interval.end)
    }

    public var body: some View {
        let tint = self.tint
        let style = self.style
        let title = item.title.isEmpty ? "(No title)" : item.title
        let small = height < style.smallHeight
        let tiny = height < style.tinyHeight
        let detail: String? = {
            switch appearance {
            case .ghost, .lifted: return nil
            case .moving: return "Moving here"
            case .normal:
                if item.kind == .personal(.pending) && !isPastPending { return status }
                if isDeclined { return "Not going · \(timeRange)" }
                switch openInvite {
                case .notAnswered: return "Not answered · \(timeRange)"
                case .maybe: return "Maybe · \(timeRange)"
                default: return timeRange
                }
            }
        }()
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: tiny ? 2 : 4) {
                if let symbol {
                    Image(systemName: symbol.name)
                        .font(.system(size: tiny ? style.tinySymbolSize : style.symbolSize, weight: .semibold))
                        .foregroundStyle(symbol.color ?? tint.title.opacity(0.85))
                }
                let titleColor = isDeclined ? tint.title.opacity(declinedText) : tint.title
                Text(title)
                    .font(.system(size: tiny ? style.tinyTitleSize : style.titleSize, weight: style.titleWeight))
                    .kerning(style.titleKerning)
                    .strikethrough(isDeclined, color: titleColor)
                    .foregroundStyle(titleColor)
                    .lineLimit(1)
            }
            if !small, let detail {
                Text(detail)
                    .font(.system(size: style.detailSize))
                    .foregroundStyle(isDeclined ? tint.title.opacity(declinedText) : tint.detail)
                    .lineLimit(1)
            }
        }
        .padding(.leading, style.leading)
        .padding(.trailing, style.trailing)
        .padding(.top, tiny ? 0 : (small ? style.smallTop : style.top))
        .padding(.bottom, tiny ? 0 : (small ? style.smallBottom : style.bottom))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .opacity(appearance == .ghost ? 0.45 : (isPastPending ? 0.7 : 1))
        .background {
            if isOutline, openInvite == .maybe {
                LinearGradient(colors: [tint.top.opacity(0.4), tint.bottom.opacity(0.4)],
                               startPoint: .top, endPoint: .bottom)
            }
            if !isOutline {
                LinearGradient(colors: isDeclined ? [tint.top.opacity(0.25), tint.bottom.opacity(0.25)] : [tint.top, tint.bottom],
                               startPoint: .top, endPoint: .bottom)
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
                RoundedRectangle(cornerRadius: style.barWidth / 2)
                    .fill(tint.bar.opacity(isDeclined ? 0.35 : 1))
                    .frame(width: style.barWidth)
                    .padding(.vertical, style.barInset)
                    .padding(.leading, style.barInset)
            }
        }
        .overlay {
            if isOutline {
                RoundedRectangle(cornerRadius: style.cornerRadius)
                    .stroke(tint.bar.opacity(appearance == .ghost ? style.ghostStroke : (openInvite != nil ? 0.8 : 0.75)),
                            style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: style.cornerRadius))
        .overlay {
            if isSelected {
                RoundedRectangle(cornerRadius: style.cornerRadius).stroke(tint.bar.opacity(0.9), lineWidth: 1)
            }
        }
        .shadow(color: .black.opacity(appearance == .lifted ? 0.35 : 0), radius: 8, y: 4)
    }
}

/// An all-day event as a small capsule above the grid.
public struct AllDayChip: View {
    let title: String
    let isWork: Bool
    /// 10.5 on Mac; larger on iPhone, where it is read at arm's length.
    let size: CGFloat

    public init(item: DayItem, size: CGFloat = 10.5) {
        self.init(title: item.title, isWork: item.kind == .work, size: size)
    }

    /// For the widget, whose rows are not `DayItem`s.
    public init(title: String, isWork: Bool, size: CGFloat = 10.5) {
        self.title = title
        self.isWork = isWork
        self.size = size
    }
    @Environment(\.colorScheme) private var scheme

    public var body: some View {
        let tint: HoldsPalette.Tint = isWork ? HoldsPalette.work(scheme) : HoldsPalette.hold(scheme)
        Text(title.isEmpty ? "(No title)" : title)
            .font(.system(size: size, weight: .medium))
            .foregroundStyle(tint.title)
            .lineLimit(1)
            .padding(.horizontal, size > 11 ? 8 : 7)
            .padding(.vertical, size > 11 ? 3 : 2)
            .background(
                LinearGradient(colors: [tint.top, tint.bottom], startPoint: .top, endPoint: .bottom),
                in: Capsule()
            )
            .help("All day")
    }
}
