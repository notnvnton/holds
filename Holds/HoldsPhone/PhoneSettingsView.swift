import CalendarBridge
import HoldsUI
import SwiftUI
import SyncCore
import UIKit

/// Settings as in the approved mockup, built from the same cards and rows
/// as onboarding: one look for every list in the app.
struct PhoneSettingsView: View {
    @Bindable var model: PhoneModel
    @Environment(\.dismiss) private var dismiss
    /// The source waiting for "Remove …?" (build 6V).
    @State private var removing: SourceEntry?

    private var targetTitle: String {
        model.targetCalendar?.title ?? "your work calendar"
    }

    private var removeTitle: String {
        let count = model.removeCount ?? 0
        if count == 0 { return "No Holds blocks in \(targetTitle)" }
        return "Remove \(count) block\(count == 1 ? "" : "s") from \(targetTitle)?"
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Space.section) {
                    // Build 5D: first, so the steps skimmed in onboarding are
                    // easy to find again (Anton, 2026-11-27 22:13).
                    GroupCard(label: "Quick access", note: "Set up once. Each opens the steps again.") {
                        NavigationLink {
                            HowToView(topic: .shortcut)
                        } label: {
                            NavRow(title: "Shortcut and Siri", subtitle: "Blocks follow when you close Calendar")
                        }
                        .buttonStyle(.plain)
                        RowDivider()
                        NavigationLink {
                            HowToView(topic: .widget)
                        } label: {
                            NavRow(title: "Widget", subtitle: "Your day on the Home and Lock Screen")
                        }
                        .buttonStyle(.plain)
                    }

                    // Build M, mockup iSettings: between Quick access and
                    // Write blocks to. The same two choices as on the Mac.
                    GroupCard(label: "Month", note: "System follows Language & Region in Settings.") {
                        Toggle("Show week numbers", isOn: Binding(
                            get: { model.showWeekNumbers },
                            set: { model.setShowWeekNumbers($0) }
                        ))
                        .font(.system(size: 17))
                        .tint(Tone.toggle)
                        .padding(.horizontal, Space.card)
                        .frame(height: Space.rowHeight)
                        RowDivider()
                        NavigationLink {
                            WeekStartPicker(model: model)
                        } label: {
                            ValueRow(title: "Week starts on", value: model.weekStart.title, chevron: true)
                                .padding(.horizontal, Space.card)
                        }
                        .buttonStyle(.plain)
                    }

                    GroupCard(
                        label: "Write blocks to",
                        note: model.isTestTarget || model.targetCalendar == nil
                            ? "Your work account's main calendar. It's the only one colleagues see."
                            : "Test mode: until stage 7 Holds writes only to “\(PhoneModel.testCalendarTitle)”. With this choice it only shows what it would do."
                    ) {
                        NavigationLink {
                            TargetPicker(model: model)
                        } label: {
                            ValueRow(title: model.targetCalendar?.title ?? "Choose", value: model.targetCalendar?.account, chevron: true)
                                .padding(.horizontal, Space.card)
                        }
                        .buttonStyle(.plain)
                    }

                    GroupCard(label: "Read from", note: unlinkedNote) {
                        CalendarChecklist(
                            calendars: model.sourceChoices,
                            isOn: { model.sourceIDs.contains($0.id) },
                            toggle: { model.toggleSource($0.id) }
                        )
                        // Build 6V, mockup S6iPhone: sources with no calendar here.
                        ForEach(model.unlinkedSources, id: \.key) { entry in
                            RowDivider()
                            UnlinkedSourceRow(entry: entry, state: model.sourceStates[entry.key])
                        }
                    }

                    ForEach(model.unlinkedSources, id: \.key) { entry in
                        GroupCard(label: entry.displayTitle, note: SourceText.removeNote(entry, target: targetTitle)) {
                            SourceActionRow(title: SourceText.pickButton(entry), color: Tone.link) {
                                model.askAbout(entry)
                            }
                            RowDivider()
                            SourceActionRow(title: SourceText.removeButton(entry), color: HoldsPalette.deleteRed) {
                                removing = entry
                            }
                        }
                    }

                    // Build 6G, mockup S6iPhone: after the calendars, no switch.
                    if let synced = model.settingsSyncedAt {
                        GroupCard(label: SetupText.cloudLabel, note: SetupText.cloudNote) {
                            ValueRow(title: SetupText.cloudRow, value: SetupText.syncedTime(synced))
                                .padding(.horizontal, Space.card)
                        }
                    }

                    // Build 5E, mockup iSettings: reminders with a time in
                    // My day and the widget, never blocked.
                    GroupCard(
                        label: "Reminders",
                        note: model.remindersBlocked
                            ? "Holds can't see your reminders. Turn on Full Access in Settings, Holds, Reminders."
                            : "Reminders with a time appear in My day and the widget. Only you see them: Holds never blocks time for them. Turning this on asks for access to Reminders."
                    ) {
                        Toggle("Show reminders", isOn: Binding(
                            get: { model.showReminders },
                            set: { on in Task { await model.setShowReminders(on) } }
                        ))
                        .font(.system(size: 17))
                        .tint(Tone.toggle)
                        .padding(.horizontal, Space.card)
                        .frame(height: Space.rowHeight)
                    }

                    GroupCard(label: "Block name", note: "Never copied: titles, notes, locations, guests.") {
                        TextField("Busy 🔒", text: $model.titleDraft)
                            .font(.system(size: 17))
                            .padding(.horizontal, Space.card)
                            .frame(height: Space.rowHeight)
                            .submitLabel(.done)
                            .onSubmit { model.commitTitle() }
                    }

                    GroupCard(label: "Don't block time for") {
                        SkipRules(model: model)
                    }

                    GroupCard(
                        label: "Sync",
                        note: "Holds updates when you open it, and in the background when iOS allows. iOS sets that pace. The shortcut updates blocks each time you close Calendar."
                    ) {
                        ValueRow(title: "Last updated",
                                 value: model.engine?.lastPassAt.map(ClockText.time) ?? "Not yet")
                            .padding(.horizontal, Space.card)
                        RowDivider()
                        Button {
                            model.syncNow()
                        } label: {
                            Text("Sync now")
                                .font(.system(size: 17))
                                .foregroundStyle(Tone.link)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .frame(height: Space.rowHeight)
                                .padding(.horizontal, Space.card)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .disabled(model.engine == nil || model.isPaused)
                        RowDivider()
                        Toggle("Pause", isOn: Binding(get: { model.isPaused }, set: { model.setPaused($0) }))
                            .font(.system(size: 17))
                            .tint(Tone.toggle)
                            .padding(.horizontal, Space.card)
                            .frame(height: Space.rowHeight)
                    }

                    // Temporary, for the measurements of build G: when iOS
                    // last ran Holds in the background, and its log to paste
                    // into the chat. Not in the mockup; removed after stage 4.
                    GroupCard(
                        label: "Background test",
                        note: "\(model.backgroundLog.count) line\(model.backgroundLog.count == 1 ? "" : "s") in the log. Temporary, for testing."
                    ) {
                        ValueRow(title: "Last background run",
                                 value: model.lastBackgroundRun.map {
                                     $0.formatted(.dateTime.day().month(.abbreviated).hour().minute())
                                 } ?? "Not yet")
                            .padding(.horizontal, Space.card)
                        RowDivider()
                        Button {
                            UIPasteboard.general.string = model.backgroundLog.joined(separator: "\n")
                            UINotificationFeedbackGenerator().notificationOccurred(.success)
                        } label: {
                            Text("Copy background log")
                                .font(.system(size: 17))
                                .foregroundStyle(Tone.link)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .frame(height: Space.rowHeight)
                                .padding(.horizontal, Space.card)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .disabled(model.backgroundLog.isEmpty)
                    }

                    GroupCard(
                        note: model.isTestTarget
                            ? "Removes every Holds block from \(targetTitle), including the ones Holds placed from your other devices. Your own events stay."
                            : "Available for “\(PhoneModel.testCalendarTitle)” only until stage 7."
                    ) {
                        Button {
                            model.prepareRemoveAll()
                        } label: {
                            Text("Remove all blocks")
                                .font(.system(size: 17))
                                .foregroundStyle(HoldsPalette.deleteRed)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .frame(height: Space.rowHeight)
                                .padding(.horizontal, Space.card)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .disabled(!model.isTestTarget)
                        .opacity(model.isTestTarget ? 1 : 0.5)
                    }
                }
                .padding(.horizontal, Space.screen)
                .padding(.vertical, 24)
            }
            .scrollIndicators(.hidden)
            .background(HoldsBackground())
            .alert(removing.map(SourceText.removeQuestion) ?? "", isPresented: Binding(
                get: { removing != nil },
                set: { if !$0 { removing = nil } }
            ), presenting: removing) { entry in
                Button("Cancel", role: .cancel) { removing = nil }
                Button("Remove", role: .destructive) {
                    model.removeSource(entry)
                    removing = nil
                }
            } message: { entry in
                Text(SourceText.removeMessage(entry, target: targetTitle))
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        model.commitTitle()
                        dismiss()
                    }
                    .tint(Tone.link)
                }
            }
            .alert(removeTitle, isPresented: Binding(
                get: { model.removeCount != nil },
                set: { if !$0 { model.cancelRemoveAll() } }
            )) {
                if (model.removeCount ?? 0) > 0 {
                    Button("Cancel", role: .cancel) { model.cancelRemoveAll() }
                    Button("Remove", role: .destructive) { model.removeAll() }
                } else {
                    Button("OK", role: .cancel) { model.cancelRemoveAll() }
                }
            } message: {
                if (model.removeCount ?? 0) > 0 {
                    Text("This deletes every Holds block in \(targetTitle), including the ones placed from your other devices. Your own events stay untouched. If Holds still runs on another device, that device adds its blocks back.")
                }
            }
        }
        // Build 6V: the source question opens over Settings while it is open.
        .sheet(item: Binding(get: { model.sourceQuestion }, set: { _ in })) { question in
            SourceQuestionView(model: model, question: question)
        }
    }

    /// One sentence per source with no calendar on this iPhone.
    private var unlinkedNote: String? {
        let lines = model.unlinkedSources.map {
            SourceText.note($0, state: model.sourceStates[$0.key], on: PhoneModel.deviceName)
        }
        return lines.isEmpty ? nil : lines.joined(separator: " ")
    }
}

/// A row with a title on the left and a value, or a chevron, on the right.
private struct ValueRow: View {
    let title: String
    var value: String? = nil
    var chevron = false

    var body: some View {
        HStack(spacing: 8) {
            Text(title)
                .font(.system(size: 17))
                .foregroundStyle(.primary)
            Spacer(minLength: 8)
            if let value {
                Text(value)
                    .font(.system(size: 17))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            if chevron {
                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.tertiary)
            }
        }
        .frame(height: Space.rowHeight)
        .contentShape(Rectangle())
    }
}

/// A row with a title, a subtitle and a chevron, as in Quick access.
private struct NavRow: View {
    let title: String
    let subtitle: String

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 17))
                    .foregroundStyle(.primary)
                Text(subtitle)
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            Image(systemName: "chevron.right")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.tertiary)
        }
        .padding(.horizontal, Space.card)
        .padding(.vertical, Space.rowBand)
        .contentShape(Rectangle())
    }
}

/// System, Monday or Sunday, as a list like Write blocks to: a tap picks
/// and goes back.
private struct WeekStartPicker: View {
    let model: PhoneModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView {
            GroupCard {
                ForEach(Array(WeekStart.allCases.enumerated()), id: \.element) { index, start in
                    if index > 0 { RowDivider() }
                    CheckRow(title: start.title, subtitle: nil, isOn: model.weekStart == start) {
                        model.setWeekStart(start)
                        dismiss()
                    }
                }
            }
            .padding(.horizontal, Space.screen)
            .padding(.vertical, 24)
        }
        .scrollIndicators(.hidden)
        .background(HoldsBackground())
        .navigationTitle("Week starts on")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// The work calendar, chosen with the same card as onboarding step 1.
private struct TargetPicker: View {
    let model: PhoneModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView {
            GroupCard(note: "Pick the main calendar of your work account. Holds adds its blocks there and never touches anything else.") {
                CalendarChecklist(
                    calendars: model.targetChoices,
                    isOn: { $0.id == model.targetID },
                    toggle: {
                        model.setTarget($0.id)
                        dismiss()
                    }
                )
            }
            .padding(.horizontal, Space.screen)
            .padding(.vertical, 24)
        }
        .scrollIndicators(.hidden)
        .background(HoldsBackground())
        .navigationTitle("Write blocks to")
        .navigationBarTitleDisplayMode(.inline)
    }
}
