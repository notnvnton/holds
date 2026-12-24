import CalendarBridge
import GoogleCalendar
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
    /// Build D4: the bubble that says what "In sync" means.
    @State private var cloudInfo = false
    @State private var fold = CalendarFold()

    private var foldRows: CalendarFold.Rows {
        fold.rows(model.sourceChoices.map(\.id), ticked: model.sourceIDs)
    }

    private var targetTitle: String {
        model.workTitle
    }

    private var removeTitle: String {
        WorkAccountText.removeQuestion(model.removeCount ?? 0, from: targetTitle)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Space.section) {
                    // Build 10A.1, mockup S10Login3 (5): accounts first. A
                    // build without a Google client has no such card.
                    if model.google.isAvailable {
                        AccountsCard(model: model)
                    }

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
                        note: targetNote,
                        noteColor: model.targetWarning == nil ? nil : HoldsPalette.amber
                    ) {
                        NavigationLink {
                            TargetPicker(model: model)
                        } label: {
                            ValueRow(title: model.hasWorkCalendar ? model.workTitle : "Choose",
                                     value: model.targetCalendar?.account
                                         ?? (model.worksOnlyInGoogle ? model.google.signedInAddress : nil), chevron: true)
                                .padding(.horizontal, Space.card)
                        }
                        .buttonStyle(.plain)
                        if model.blocksWait {
                            RowDivider()
                            VStack(alignment: .leading, spacing: 2) {
                                Text(WorkAccountText.ready(model.previewNewCount))
                                    .font(.system(size: 17))
                                Text(WorkAccountText.colleaguesSee(model.blockTitle))
                                    .font(.system(size: 13))
                                    .foregroundStyle(.secondary)
                            }
                            .padding(.horizontal, Space.card)
                            .padding(.vertical, Space.rowBand)
                            RowDivider()
                            SourceActionRow(title: WorkAccountText.addBlocks(model.previewNewCount), color: Tone.link) {
                                model.allowBlocks()
                            }
                        }
                    }

                    GroupCard(label: "Read from", note: unlinkedNote) {
                        let rows = foldRows
                        CalendarChecklist(
                            calendars: rows.shown.compactMap { id in model.sourceChoices.first { $0.id == id } },
                            isOn: { model.sourceIDs.contains($0.id) },
                            toggle: { calendar in
                                withAnimation(.easeInOut(duration: 0.28)) {
                                    fold.hold(model.sourceChoices.map(\.id), ticked: model.sourceIDs)
                                    model.toggleSource(calendar.id)
                                }
                            }
                        )
                        if rows.hasRow {
                            RowDivider()
                            CalendarFoldRow(title: CalendarFold.title(hidden: rows.hidden), isOpen: fold.isOpen) {
                                withAnimation(.easeInOut(duration: 0.28)) { fold.toggle(ticked: model.sourceIDs) }
                            }
                        }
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

                    if model.showsNewPlans {
                        GroupCard(label: NewPlanText.section, note: model.newPlanNote,
                                  noteColor: model.missingNewPlanTitle == nil ? nil : HoldsPalette.amber) {
                            NavigationLink {
                                NewPlansPicker(model: model)
                            } label: {
                                ValueRow(title: NewPlanText.row, value: model.newPlanCalendar?.title ?? NewPlanText.choose,
                                         valueColor: model.newPlanCalendar == nil ? Tone.link : .secondary, chevron: true)
                                    .padding(.horizontal, Space.card)
                            }
                            .buttonStyle(.plain)
                        }
                        .transition(.opacity)
                    }

                    // Build 6G, mockup S6iPhone: after the calendars, no switch.
                    // Build D4, mockup S6hCloudStatus: "In sync" or "Not syncing";
                    // a tap on the row shows what is checked and the last
                    // change, as the tooltip does on Mac.
                    if model.settingsSyncedAt != nil {
                        GroupCard(label: SetupText.cloudLabel,
                                  note: model.cloudAvailable ? SetupText.cloudNote : SetupText.cloudOffNote(here: PhoneModel.deviceName)) {
                            Button { if model.cloudAvailable { cloudInfo = true } } label: {
                                CloudStatusRow(ok: model.cloudAvailable, showsInfo: $cloudInfo,
                                               detail: SetupText.cloudDetail(here: PhoneModel.deviceName,
                                                                             lastChange: model.cloudLastChange,
                                                                             by: model.cloudLastDevice))
                            }
                            .buttonStyle(.plain)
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
                                 value: model.connection.isOffline ? OfflineText.label
                                     : model.engine?.lastPassAt.map { ClockText.time($0) } ?? "Not yet")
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

                    GroupCard(
                        note: model.removeMessage ?? (model.writesBlocks
                            ? "Removes every Holds block from \(targetTitle), including the ones Holds placed from your other devices. Your own events stay."
                            : "Choose a work calendar first.")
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
                        .disabled(!model.writesBlocks || model.isRemoving)
                        .opacity(model.writesBlocks && !model.isRemoving ? 1 : 0.5)
                    }

                    // Release 1.0 (12), mockup SReleaseLinks: the same links
                    // as in Mac Settings, with the version for support mail.
                    GroupCard(label: "Holds", note: HoldsLinks.versionLine()) {
                        LinkButtonRow(title: "Privacy Policy", url: HoldsLinks.privacy)
                        RowDivider()
                        LinkButtonRow(title: "Support", url: HoldsLinks.support)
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
            .confirmationDialog(WorkAccountText.signOutTitle, isPresented: $model.asksToSignOut, titleVisibility: .visible) {
                Button(WorkAccountText.removeAndSignOut, role: .destructive) { model.removeBlocksAndSignOut() }
                Button(WorkAccountText.keepAndSignOut) { model.signOut() }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text(WorkAccountText.signOutText(PhoneModel.deviceName))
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
        .sheet(item: Binding(get: { model.turnOffQuestion }, set: { if $0 == nil { model.cancelTurnOff() } })) { question in
            NavigationStack {
                NewPlanQuestionView(model: model, question: question,
                                    pick: { id in withAnimation(.easeInOut(duration: 0.28)) { model.answerTurnOff(id) } },
                                    cancel: { model.cancelTurnOff() })
            }
        }
    }

    private var targetNote: String {
        if model.isFindingWorkCalendar { return WorkAccountText.finding }
        return model.targetWarning ?? model.workCalendarNote
            ?? "Your work account's main calendar. It's the only one colleagues see."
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
    var valueColor: Color = .secondary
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
                    .foregroundStyle(valueColor)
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

/// "Settings" and its status (build D4): a check and "In sync" with an info
/// mark, or a warning and "Not syncing".
private struct CloudStatusRow: View {
    let ok: Bool
    @Binding var showsInfo: Bool
    let detail: String

    var body: some View {
        HStack(spacing: 7) {
            Text(SetupText.cloudRow)
                .font(.system(size: 17))
                .foregroundStyle(.primary)
            Spacer(minLength: 8)
            // D4.1 (Anton 18:49: the bubble pointed at the middle of the row):
            // the bubble hangs off the status itself, its arrow under the
            // info mark.
            HStack(spacing: 7) {
                Image(systemName: ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                    .foregroundStyle(ok ? Tone.sage
                                        : HoldsPalette.adaptive(dark: HoldsPalette.rgb(224, 164, 88), light: HoldsPalette.rgb(158, 104, 22)))
                Text(ok ? SetupText.cloudInSync : SetupText.cloudOff)
                    .font(.system(size: 17))
                    .foregroundStyle(.secondary)
                if ok {
                    Image(systemName: "info.circle")
                        .font(.system(size: 15))
                        .foregroundStyle(.tertiary)
                }
            }
            // D4.2 (Anton 18:58: "on the left"): the bubble opens to the left of the
            // status, its arrow on its right edge pointing at it. Below the
            // row iOS pushed it against the screen edge (18:55). The edge is
            // honoured since the iOS 18 SDK; before, iOS chose it.
            .popover(isPresented: $showsInfo, attachmentAnchor: .rect(.bounds), arrowEdge: .trailing) {
                Text(detail)
                    .font(.system(size: 13))
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(width: 210, alignment: .leading)
                    .padding(12)
                    .presentationCompactAdaptation(.popover)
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
struct TargetPicker: View {
    let model: PhoneModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView {
            VStack(spacing: Space.section) {
                if model.showsAccountChoice { WorkAccountCard(model: model) }
                GroupCard(label: "On this iPhone", note: pickNote,
                          noteColor: model.targetWarning == nil ? nil : HoldsPalette.amber) {
                    CalendarChecklist(
                        calendars: model.targetChoices,
                        isOn: { $0.id == model.targetID },
                        toggle: {
                            model.setTarget($0.id)
                            dismiss()
                        }
                    )
                }
            }
            .padding(.horizontal, Space.screen)
            .padding(.vertical, 24)
        }
        .scrollIndicators(.hidden)
        .background(HoldsBackground())
        .navigationTitle("Write blocks to")
        .navigationBarTitleDisplayMode(.inline)
        .animation(.easeInOut(duration: 0.28), value: model.showsAccountChoice)
    }

    private var pickNote: String {
        if model.isFindingWorkCalendar { return WorkAccountText.finding }
        return model.targetWarning ?? model.workCalendarNote
            ?? "Pick the main calendar of your work account. Holds adds its blocks there and never touches anything else."
    }
}

/// "5 more calendars", or "Show fewer".
private struct CalendarFoldRow: View {
    let title: String
    let isOpen: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Text(title)
                    .font(.system(size: 17))
                Spacer(minLength: 8)
                Image(systemName: "chevron.down")
                    .font(.system(size: 13, weight: .semibold))
                    .rotationEffect(.degrees(isOpen ? 180 : 0))
            }
            .foregroundStyle(Tone.link)
            .frame(height: Space.rowHeight)
            .padding(.horizontal, Space.card)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// The calendar new plans go to, picked from the ticked ones.
private struct NewPlansPicker: View {
    let model: PhoneModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView {
            GroupCard(note: model.newPlanNote,
                      noteColor: model.missingNewPlanTitle == nil ? nil : HoldsPalette.amber) {
                CalendarChecklist(
                    calendars: model.planCalendars,
                    isOn: { $0.id == model.newPlanCalendar?.id },
                    toggle: {
                        model.chooseNewPlans($0.id)
                        dismiss()
                    }
                )
            }
            .padding(.horizontal, Space.screen)
            .padding(.vertical, 24)
        }
        .scrollIndicators(.hidden)
        .background(HoldsBackground())
        .navigationTitle(NewPlanText.row)
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// A row that opens a page in Safari or a new email (release 1.0, 12).
private struct LinkButtonRow: View {
    let title: String
    let url: URL
    @Environment(\.openURL) private var openURL

    var body: some View {
        Button {
            openURL(url)
        } label: {
            HStack {
                Text(title)
                    .font(.system(size: 17))
                    .foregroundStyle(Tone.link)
                Spacer()
                Image(systemName: "arrow.up.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Tone.link)
            }
            .frame(height: Space.rowHeight)
            .padding(.horizontal, Space.card)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
