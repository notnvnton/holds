import AppKit
import CalendarBridge
import SwiftUI

struct MenuContent: View {
    let model: AppModel
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Holds").font(.headline)

            status
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)

            if model.engine != nil && !model.isTestTarget {
                Text("Dry run: until Holds replaces your n8n sync, it writes only to a calendar named “\(AppModel.testCalendarTitle)”.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if let engine = model.engine, !engine.log.isEmpty {
                Divider()
                Text("Recent activity")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                ForEach(Array(engine.log.suffix(6).reversed())) { entry in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(entry.date, format: .dateTime.hour().minute())
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                        Text(entry.text)
                            .lineLimit(2)
                    }
                    .font(.caption)
                }
            }

            Divider()

            HStack {
                Button("Sync now") { model.engine?.syncNow() }
                    .disabled(model.engine == nil || model.isPaused)
                Button(model.isPaused ? "Resume" : "Pause") { model.setPaused(!model.isPaused) }
                    .disabled(model.engine == nil)
                Spacer()
            }

            Divider()

            HStack {
                Button("Settings…") {
                    NSApp.activate()
                    openSettings()
                }
                Spacer()
                Button("Quit Holds") { NSApp.terminate(nil) }
            }
        }
        .padding(14)
        .frame(width: 330)
    }

    @ViewBuilder
    private var status: some View {
        switch model.access {
        case .unknown:
            Text("Checking calendar access…")
        case .denied:
            VStack(alignment: .leading, spacing: 6) {
                Text("Holds needs access to your calendars.")
                Button("Open Privacy Settings") { model.openPrivacySettings() }
            }
        case .granted:
            if let engine = model.engine {
                if engine.isPaused {
                    Text("Paused. Blocks are not updated.")
                } else if engine.isPassing {
                    Text("Syncing…")
                } else if let error = engine.lastError {
                    Text(error).foregroundStyle(.red)
                } else if let count = engine.heldBackDeletes {
                    Text("Held back \(count) deletions. That many at once looks like a mistake, so nothing was removed.")
                        .foregroundStyle(.orange)
                } else if let last = engine.lastPassAt {
                    Text("Up to date. Checked \(last, style: .relative) ago.")
                } else {
                    Text("Starting…")
                }
            } else {
                Text("Choose a work calendar and at least one personal calendar in Settings.")
            }
        }
    }
}
