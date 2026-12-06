import CoreGraphics

// Where the Mac's cards go (first build of stage 6, mockup MacDetails2,
// 2026-11-28): the details card next to the clicked plan, the editor card
// under or above the plan, and which line of a Month day was clicked. Plain
// geometry, kept apart from the views so it can be tested.

/// Where a card sits next to the frame it belongs to.
public enum CardSide: Equatable, Sendable {
    /// To the right of the frame, its arrow on its left edge.
    case right
    /// To the left of the frame, its arrow on its right edge.
    case left
    /// No room on either side (Day, a full-width plan): over the frame's
    /// right part, with no arrow.
    case over
    /// Under the frame, its arrow on its top edge: an all-day event, whose
    /// chip sits above the grid.
    case below
}

public struct CardPlacement: Equatable, Sendable {
    public let origin: CGPoint
    public let side: CardSide
    /// From the card's top to the top of its arrow.
    public let arrowY: CGFloat
    /// `below` only: from the card's left edge to the left of its arrow.
    public let arrowX: CGFloat

    public init(origin: CGPoint, side: CardSide, arrowY: CGFloat, arrowX: CGFloat = 0) {
        self.origin = origin
        self.side = side
        self.arrowY = arrowY
        self.arrowX = arrowX
    }

    /// The details card under an all-day chip: its left edge under the
    /// chip's, moved left only as far as needed to stay inside `bounds`, and
    /// its top just under the top of what is on screen, so the arrow points
    /// up at the chip.
    public static func below(anchor: CGRect, size: CGSize, bounds: CGRect,
                             margin: CGFloat = 8, arrow: CGFloat = 12) -> CardPlacement {
        let rightmost = max(bounds.maxX - size.width - margin, bounds.minX)
        let x = min(max(anchor.minX, bounds.minX), rightmost)
        let y = max(anchor.maxY, bounds.minY) + arrow / 2 + 2
        let pointAt = anchor.minX + min(anchor.width / 2, 24)
        let arrowX = min(max(pointAt - x - arrow / 2, 12), max(size.width - 12 - arrow, 12))
        return CardPlacement(origin: CGPoint(x: x, y: y), side: .below, arrowY: 0, arrowX: arrowX)
    }

    /// The details card beside `anchor`, kept inside `bounds`: the grid's width
    /// and the part of the day that is on screen.
    public static func beside(anchor: CGRect, size: CGSize, bounds: CGRect,
                              gap: CGFloat = 8, margin: CGFloat = 8, arrow: CGFloat = 12) -> CardPlacement {
        let side: CardSide
        let x: CGFloat
        if anchor.maxX + gap + size.width <= bounds.maxX {
            side = .right
            x = anchor.maxX + gap
        } else if anchor.minX - gap - size.width >= bounds.minX {
            side = .left
            x = anchor.minX - gap - size.width
        } else {
            side = .over
            x = max(bounds.maxX - size.width - margin, bounds.minX)
        }

        // A little above the plan's top, as in the mockup, then kept on screen.
        let low = bounds.minY + margin
        let high = bounds.maxY - size.height - margin
        let preferred = anchor.minY - 16
        let y = high < low ? low : min(max(preferred, low), high)

        // The arrow points at the middle of the part of the plan on screen.
        let top = max(anchor.minY, bounds.minY)
        let bottom = min(anchor.maxY, bounds.maxY)
        let middle = top < bottom ? (top + bottom) / 2 : anchor.midY
        let arrowLow: CGFloat = 12
        let arrowHigh = max(size.height - 12 - arrow, arrowLow)
        let arrowY = min(max(middle - y - arrow / 2, arrowLow), arrowHigh)

        return CardPlacement(origin: CGPoint(x: x, y: y), side: side, arrowY: arrowY)
    }

    /// The top of the editor card: under the plan if it fits in what is on
    /// screen, else above it, else at the bottom of what is on screen. Before
    /// this, only the whole day was checked, and near the bottom of the window
    /// the card's buttons were cut off (Anton's screenshot, 2026-11-28 00:37).
    public static func editorTop(plan: CGRect, height: CGFloat, visibleTop: CGFloat, visibleBottom: CGFloat,
                                 gap: CGFloat = 6) -> CGFloat {
        if plan.maxY + gap + height <= visibleBottom { return plan.maxY + gap }
        if plan.minY - gap - height >= visibleTop { return plan.minY - gap - height }
        return max(visibleBottom - gap - height, visibleTop)
    }
}

/// The lines of a Month day, from the mockup WinMonth (build M): 5 above the
/// day's number, the number 22 high, then lines 16 high and 3 apart, 4 below.
public enum MonthLines {
    public static let top: CGFloat = 5
    public static let number: CGFloat = 22
    public static let spacing: CGFloat = 3
    public static let lineHeight: CGFloat = 16
    public static let bottom: CGFloat = 4

    /// Lines that fit under the number in a day this high, three at most.
    public static func lines(fitting height: CGFloat) -> Int {
        let free = height - top - bottom - number
        return min(max(Int((free / (lineHeight + spacing)).rounded(.down)), 0), 3)
    }

    /// How many of a day's events get a line, and how many go into "+N more":
    /// everything fits, or one line less and "+N more" on the last.
    public static func shown(total: Int, lines: Int) -> (shown: Int, more: Int) {
        let shown = total <= lines ? total : max(lines - 1, 0)
        return (shown, total - shown)
    }

    /// The line under a point, measured from the top of the day. A click in
    /// the 3 points between two lines counts for the line above. nil above
    /// the first line, on the day's number.
    public static func line(atY y: CGFloat) -> Int? {
        let first = top + number + spacing
        guard y >= first else { return nil }
        return Int(((y - first) / (lineHeight + spacing)).rounded(.down))
    }
}
