import CalendarBridge
import HoldsUI
import SwiftUI

/// Build B: a temporary home with the sync status and the activity log.
/// My day replaces it in build C.
struct HomeView: View {
    @Bindable var model: PhoneModel
    @State private var showsSettings = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    StatusCard(model: model)
                    if let message = model.message {
                        Text(message)
                            .font(.system(size: 14))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 4)
                    }
                    ActivityCard(entries: model.engine?.log ?? [])
                    Text("My day comes in the next build.")
                        .font(.system(size: 13))
                        .foregroundStyle(.tertiary)
                        .frame(maxWidth: .infinity)
                }
                .padding(20)
            }
            .scrollIndicators(.hidden)
            .background(HoldsBackground())
            .navigationTitle("Holds")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        showsSettings = true
                    } label: {
                        Image(systemName: "gearshape")
                    }
                    .tint(Tone.link)
                    .accessibilityLabel("Settings")
                }
            }
            .sheet(isPresented: $showsSettings) {
                PhoneSettingsView(model: model)
            }
        }
    }
}

private struct StatusCard: View {
    let model: PhoneModel

    private var status: (symbol: String, color: Color, title: String, detail: String) {
        guard model.isConfigured, let engine = model.engine else {
            return ("gearshape.fill", HoldsPalette.amber, "Finish setup", "Choose your calendars in Settings.")
        }
        if model.isPaused {
            return ("pause.circle.fill", .gray, "Paused", "Holds isn't changing your work calendar.")
        }
        if let error = engine.lastError {
            return ("exclamationmark.triangle.fill", HoldsPalette.deleteRed, "Couldn't sync", error)
        }
        if engine.isPassing {
            return ("arrow.triangle.2.circlepath.circle.fill", Tone.sage, "Updating", "Reading your calendars.")
        }
        let last = engine.lastPassAt.map { "Last updated \($0.formatted(date: .omitted, time: .shortened))." } ?? "Not updated yet."
        if !model.isTestTarget {
            return ("eye.circle.fill", HoldsPalette.amber, "Test mode",
                    "Nothing is written: for now Holds writes only to “\(PhoneModel.testCalendarTitle)”. \(last)")
        }
        return ("checkmark.circle.fill", Tone.ok, "Up to date", last)
    }

    var body: some View {
        let status = self.status
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: status.symbol)
                    .font(.system(size: 28))
                    .foregroundStyle(status.color)
                VStack(alignment: .leading, spacing: 3) {
                    Text(status.title).font(.system(size: 18, weight: .semibold))
                    Text(status.detail)
                        .font(.system(size: 14))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if let target = model.targetCalendar {
                Text("Blocks go to \(target.title) · \(model.activeSourceIDs.count) personal calendar\(model.activeSourceIDs.count == 1 ? "" : "s")")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
            }
            Button("Sync now") { model.syncNow() }
                .buttonStyle(SagePrimaryButtonStyle())
                .disabled(model.engine == nil || model.isPaused)
        }
        .padding(16)
        .glassCard()
    }
}

private struct ActivityCard: View {
    let entries: [EngineLogEntry]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Activity").font(.system(size: 17, weight: .medium))
            if entries.isEmpty {
                Text("Nothing yet.").font(.system(size: 14)).foregroundStyle(.secondary)
            } else {
                ForEach(entries.suffix(30).reversed()) { entry in
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text(entry.date.formatted(date: .omitted, time: .standard))
                            .font(.system(size: 12).monospacedDigit())
                            .foregroundStyle(.tertiary)
                        Text(entry.text)
                            .font(.system(size: 13))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard()
    }
}
