import SwiftUI

/// Hour lines and labels and the lines between days, drawn as one picture
/// instead of a hundred small views, and taking no touches.
public struct DayGridBackground: View {
    public struct Style: Equatable {
        public var lineColor: Color
        public var labelSize: CGFloat
        public var labelColor: Color
        /// How far above its hour line a label's top sits.
        public var labelRise: CGFloat
        /// A line before the first day too, not only between days.
        public var lineBeforeFirstDay: Bool
        public var shadesWeekends: Bool
        /// The lines between days, when they differ from the hour lines
        /// (the Mac: 0.07 against 0.075). nil draws them like the hour lines.
        public var dayLineColor: Color?

        public init(lineColor: Color, labelSize: CGFloat, labelColor: Color, labelRise: CGFloat,
                    lineBeforeFirstDay: Bool, shadesWeekends: Bool, dayLineColor: Color? = nil) {
            self.lineColor = lineColor
            self.labelSize = labelSize
            self.labelColor = labelColor
            self.labelRise = labelRise
            self.lineBeforeFirstDay = lineBeforeFirstDay
            self.shadesWeekends = shadesWeekends
            self.dayLineColor = dayLineColor
        }

        /// The iPhone mockups My day, Day and 3 Days.
        public static let phone = Style(
            // Build 6D: the light theme on iPhone uses the same lines in dark ink.
            lineColor: HoldsPalette.adaptive(dark: HoldsPalette.rgb(255, 255, 255, 0.09),
                                             light: HoldsPalette.rgb(0, 0, 0, 0.09)),
            labelSize: 11,
            labelColor: HoldsPalette.adaptive(dark: HoldsPalette.rgb(235, 235, 245, 0.34),
                                              light: HoldsPalette.rgb(60, 60, 67, 0.6)),
            labelRise: 7,
            lineBeforeFirstDay: false,
            shadesWeekends: false
        )
    }

    let metrics: GridMetrics
    /// Each at midnight, left to right.
    let days: [Date]
    let style: Style

    public init(metrics: GridMetrics, days: [Date], style: Style) {
        self.metrics = metrics
        self.days = days
        self.style = style
    }

    public var body: some View {
        let metrics = self.metrics
        let days = self.days
        let style = self.style
        // Build 6M: "1 PM" on a 12-hour clock, as the times in the rows.
        let labels = (0..<24).map { ClockText.hour($0) }
        Canvas { context, size in
            let gridX = metrics.labelWidth + metrics.gap
            for hour in 0..<24 {
                let y = CGFloat(hour) * metrics.hourHeight
                context.fill(Path(CGRect(x: gridX, y: y, width: max(size.width - gridX, 0), height: 0.5)),
                             with: .color(style.lineColor))
                let label = Text(labels[hour])
                    .font(.system(size: style.labelSize).monospacedDigit())
                    .foregroundColor(style.labelColor)
                context.draw(label, at: CGPoint(x: metrics.labelWidth, y: y - style.labelRise), anchor: .topTrailing)
            }
            guard days.count > 1 || style.lineBeforeFirstDay || style.shadesWeekends else { return }
            let width = metrics.dayWidth(total: size.width, days: days.count)
            for (index, day) in days.enumerated() {
                let x = gridX + CGFloat(index) * width
                if style.shadesWeekends && Calendar.current.isDateInWeekend(day) {
                    context.fill(Path(CGRect(x: x, y: 0, width: width, height: size.height)),
                                 with: .color(.primary.opacity(0.025)))
                }
                if index > 0 || style.lineBeforeFirstDay {
                    context.fill(Path(CGRect(x: x, y: 0, width: 0.5, height: size.height)),
                                 with: .color(style.dayLineColor ?? style.lineColor))
                }
            }
        }
    }
}
