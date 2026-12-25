import AppKit
import GoogleCalendar
import HoldsUI
import SwiftUI
import SyncCore

/// Over the day while a calendar is missing. Gone once it is picked.
struct DayGapCard: View {
    let model: AppModel
    let gap: DayGap
    /// The window has room for the buttons beside the words.
    var wide = false
    let pick: () -> Void

    private var offersSignIn: Bool {
        gap == .noWorkCalendar && model.google.isAvailable && model.google.signedInAddress == nil
    }

    /// What came of the last sign-in or search, if it left nothing picked.
    private var note: String? {
        guard gap == .noWorkCalendar else { return nil }
        return model.isFindingWorkCalendar ? WorkAccountText.finding : model.google.message ?? model.workCalendarNote
    }

    var body: some View {
        Group {
            if wide {
                // Two lines at most, and never at its full height by force: the
                // window's side panel measures the day at no width at all, where
                // wrapped words would claim more height than the window has.
                HStack(spacing: 18) {
                    words
                        .lineLimit(2)
                    HStack(spacing: 8) { Group { buttons }.frame(width: 172) }
                }
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    words
                        .fixedSize(horizontal: false, vertical: true)
                    VStack(spacing: 6) { buttons }
                }
            }
        }
        .padding(wide ? 14 : 12)
        .background(DayGapSurface(radius: 10))
    }

    private var words: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(gap.title)
                .font(.system(size: 13, weight: .semibold))
            Text(gap.text)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
            if let note {
                Text(note)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private var buttons: some View {
        Button(gap.button, action: pick)
            .buttonStyle(HoldsButtonStyle(prominent: true))
            .disabled(model.isFindingWorkCalendar)
        if offersSignIn {
            Button(WorkAccountText.signIn) { model.signInToGoogle() }
                .buttonStyle(HoldsButtonStyle())
                .disabled(model.google.status == .signingIn)
        }
    }
}
