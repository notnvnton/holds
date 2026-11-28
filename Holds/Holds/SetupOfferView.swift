import HoldsUI
import SwiftUI
import SyncCore

/// Build 6G, mockup S6Mac screen 3: "Use your iPhone setup?" in the window
/// of a Mac that has no setup yet, while the iPhone's setup is in iCloud.
struct SetupOfferCard: View {
    let model: AppModel
    let setup: SharedSetup

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Welcome")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(HoldsPalette.rgb(111, 168, 153))
            Text(SetupText.heading(from: setup.device))
                .font(.system(size: 15, weight: .semibold))
            Text(SetupText.body(from: setup.device))
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 6) {
                Text(SetupText.summaryLabel(from: setup.device))
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 4)
                VStack(spacing: 0) {
                    let rows = SetupText.rows(setup)
                    ForEach(rows.indices, id: \.self) { index in
                        if index > 0 { Divider() }
                        HStack(alignment: .firstTextBaseline, spacing: 12) {
                            Text(rows[index].title)
                            Spacer(minLength: 12)
                            Text(rows[index].value)
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.trailing)
                        }
                        .font(.system(size: 13))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                    }
                }
                .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.05)))
            }
            Text(SetupText.summaryNote)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 4)
            HStack(spacing: 8) {
                Spacer()
                if model.offersOverOwnSetup {
                    Button(SetupText.laterButton) { model.postponeSetupOffer() }
                } else {
                    Button(SetupText.freshButton) { model.startFresh() }
                }
                Button(SetupText.useButton(from: setup.device)) { model.useSetupOffer() }
                    .buttonStyle(.borderedProminent)
                    .tint(HoldsPalette.rgb(111, 168, 153))
                    .keyboardShortcut(.defaultAction)
            }
            .controlSize(.large)
            .padding(.top, 6)
        }
        .padding(24)
        .frame(maxWidth: 440)
    }
}

/// Build 6G, mockups S6Mac and S6iPhone: "iCloud · Settings synced 11:42",
/// no switch. Shown once this Mac uses the shared setup.
struct CloudSection: View {
    let synced: Date

    var body: some View {
        Section(SetupText.cloudLabel) {
            LabeledContent(SetupText.cloudRow) {
                Text(SetupText.syncedTime(synced))
                    .monospacedDigit()
            }
            Text(SetupText.cloudNote)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}
