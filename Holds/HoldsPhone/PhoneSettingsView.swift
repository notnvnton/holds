import CalendarBridge
import GoogleCalendar
import HoldsUI
import SwiftUI
import SyncCore
import UIKit

/// Settings: the same sections, order and words as on the Mac.
struct PhoneSettingsView: View {
    @Bindable var model: PhoneModel
    @Environment(\.dismiss) private var dismiss
    /// The source waiting for "Remove …?".
    @State private var removing: SourceEntry?
    /// The bubble that says what "In sync" means.
    @State private var cloudInfo = false
    @State private var fold = CalendarFold()
    @FocusState private var editsTitle: Bool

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
                VStack(alignment: .leading, spacing: 32) {
                    calendars
                    blocks
                    notifications
                    look
                    shortcuts
                    dangerZone
                    helpSection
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
                    Text(SettingsText.removeWarning(from: targetTitle))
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
            ?? SettingsText.blocksGoToNote
    }

    /// One sentence per source with no calendar on this iPhone.
    private var unlinkedNote: String? {
        let lines = model.unlinkedSources.map {
            SourceText.note($0, state: model.sourceStates[$0.key], on: PhoneModel.deviceName)
        }
        return lines.isEmpty ? nil : lines.joined(separator: " ")
    }
}

// MARK: The sections

private extension PhoneSettingsView {
    var calendars: some View {
        SettingsSection(title: SettingsText.calendars) {
            // A build without a Google client has no accounts.
            if model.google.isAvailable {
                AccountsCard(model: model)
            }

            SettingsCard(note: targetNote, noteColor: model.targetWarning == nil ? nil : HoldsPalette.amber) {
                NavigationLink {
                    TargetPicker(model: model)
                } label: {
                    ValueRow(title: SettingsText.blocksGoTo,
                             value: model.hasWorkCalendar ? model.workTitle : "Choose",
                             valueColor: model.hasWorkCalendar ? .secondary : Tone.link, chevron: true)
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

            SettingsCard(label: SettingsText.personalCalendars, note: unlinkedNote) {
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
                // Sources with no calendar on this iPhone.
                ForEach(model.unlinkedSources, id: \.key) { entry in
                    RowDivider()
                    UnlinkedSourceRow(entry: entry, state: model.sourceStates[entry.key])
                }
            }

            ForEach(model.unlinkedSources, id: \.key) { entry in
                SettingsCard(label: entry.displayTitle, note: SourceText.removeNote(entry, target: targetTitle)) {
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
                SettingsCard(note: model.newPlanNote,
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
        }
    }

    var blocks: some View {
        SettingsSection(title: SettingsText.blocks) {
            SettingsCard(note: SettingsText.blockNameNote) {
                HStack(spacing: 12) {
                    Text(SettingsText.blockName)
                        .foregroundStyle(.primary)
                    TextField("Busy 🔒", text: $model.titleDraft)
                        .multilineTextAlignment(.trailing)
                        .foregroundStyle(.secondary)
                        .focused($editsTitle)
                        .submitLabel(.done)
                        .onSubmit { model.commitTitle() }
                }
                .font(.system(size: 17))
                .padding(.horizontal, Space.card)
                .frame(height: Space.rowHeight)
                .contentShape(Rectangle())
                .onTapGesture { editsTitle = true }
            }

            SettingsCard(label: SettingsText.dontBlock) {
                SkipRules(model: model)
            }

            SettingsCard(note: "Holds updates when you open it, and in the background when iOS allows.") {
                ValueRow(title: "Last updated",
                         value: model.connection.isOffline ? OfflineText.label
                             : model.engine?.lastPassAt.map { ClockText.time($0) } ?? "Not yet")
                    .padding(.horizontal, Space.card)
                RowDivider()
                SourceActionRow(title: "Sync now", color: Tone.link) { model.syncNow() }
                    .disabled(model.engine == nil || model.isPaused)
                RowDivider()
                Toggle("Pause", isOn: Binding(get: { model.isPaused }, set: { model.setPaused($0) }))
                    .font(.system(size: 17))
                    .tint(Tone.toggle)
                    .padding(.horizontal, Space.card)
                    .frame(height: Space.rowHeight)
            }
        }
    }

    var notifications: some View {
        SettingsSection(title: SettingsText.notifications) {
            if model.worksOnlyInGoogle { meetingNotifications }
            SettingsCard(note: SettingsText.remindersNote(blocked: model.remindersBlocked, on: PhoneModel.deviceName),
                         noteColor: model.remindersBlocked ? HoldsPalette.amber : nil) {
                Toggle(SettingsText.showReminders, isOn: Binding(
                    get: { model.showReminders },
                    set: { on in Task { await model.setShowReminders(on) } }
                ))
                .font(.system(size: 17))
                .tint(Tone.toggle)
                .padding(.horizontal, Space.card)
                .frame(height: Space.rowHeight)
                if model.remindersBlocked {
                    RowDivider()
                    SourceActionRow(title: "Open Settings", color: Tone.link) { model.openSettingsApp() }
                }
            }
        }
    }

    private var meetingNotifications: some View {
        let refused = model.notifiesMeetings && model.notificationsRefused
        return SettingsCard(note: SettingsText.notifyNote(refused: refused, on: PhoneModel.deviceName),
                            noteColor: refused ? HoldsPalette.amber : nil) {
            Toggle(SettingsText.notifyMeetings, isOn: Binding(
                get: { model.notifiesMeetings },
                set: { on in Task { await model.setNotifiesMeetings(on) } }
            ))
            .font(.system(size: 17))
            .tint(Tone.toggle)
            .padding(.horizontal, Space.card)
            .frame(minHeight: Space.rowHeight)
            if refused {
                RowDivider()
                SourceActionRow(title: "Open Settings", color: Tone.link) { model.openNotificationSettings() }
            }
        }
    }

    var look: some View {
        SettingsSection(title: SettingsText.look) {
            SettingsCard {
                NavigationLink {
                    WeekStartPicker(model: model)
                } label: {
                    ValueRow(title: SettingsText.weekStartsOn, value: model.weekStart.title, chevron: true)
                        .padding(.horizontal, Space.card)
                }
                .buttonStyle(.plain)
                RowDivider()
                Toggle(isOn: Binding(
                    get: { model.showWeekNumbers },
                    set: { model.setShowWeekNumbers($0) }
                )) {
                    RowTitle(title: SettingsText.weekNumbers, subtitle: SettingsText.weekNumbersNote)
                }
                .tint(Tone.toggle)
                .padding(.horizontal, Space.card)
                .padding(.vertical, Space.rowBand)
            }
        }
    }

    var shortcuts: some View {
        SettingsSection(title: SettingsText.shortcuts) {
            SettingsCard {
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
        }
    }

    var dangerZone: some View {
        SettingsSection(title: SettingsText.dangerZone, color: HoldsPalette.danger) {
            SettingsCard(note: cloudNote, look: .danger) {
                if model.settingsSyncedAt != nil {
                    // A tap shows what is checked and the last change, as the
                    // tooltip does on the Mac.
                    Button { if model.cloudAvailable { cloudInfo = true } } label: {
                        CloudStatusRow(ok: model.cloudAvailable, showsInfo: $cloudInfo,
                                       detail: SetupText.cloudDetail(here: PhoneModel.deviceName,
                                                                     lastChange: model.cloudLastChange,
                                                                     by: model.cloudLastDevice))
                    }
                    .buttonStyle(.plain)
                    RowDivider()
                }
                Button { model.prepareRemoveAll() } label: {
                    HStack(spacing: 12) {
                        RowTitle(title: SettingsText.removeAll,
                                 subtitle: SettingsText.removeNote(message: model.removeMessage,
                                                                   hasWorkCalendar: model.writesBlocks),
                                 color: HoldsPalette.danger)
                        Spacer(minLength: 8)
                        if model.isRemoving { ProgressView() }
                    }
                    .padding(.horizontal, Space.card)
                    .padding(.vertical, Space.rowBand)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(!model.writesBlocks || model.isRemoving)
                .opacity(model.writesBlocks && !model.isRemoving ? 1 : 0.5)
            }
        }
    }

    var cloudNote: String? {
        guard model.settingsSyncedAt != nil else { return nil }
        return model.cloudAvailable ? SetupText.cloudNote : SetupText.cloudOffNote(here: PhoneModel.deviceName)
    }

    var helpSection: some View {
        SettingsSection(title: SettingsText.help) {
            SettingsCard {
                LinkButtonRow(title: SettingsText.support, url: HoldsLinks.support)
                RowDivider()
                LinkButtonRow(title: SettingsText.privacy, url: HoldsLinks.privacy)
                RowDivider()
                ValueRow(title: SettingsText.version, value: HoldsLinks.version())
                    .padding(.horizontal, Space.card)
            }
        }
    }
}

// MARK: Pieces

/// A section of Settings: its name, then its cards.
struct SettingsSection<Content: View>: View {
    let title: String
    var color: Color = Ink.primary
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(title)
                .font(.system(size: 22, weight: .bold))
                .foregroundStyle(color)
                .padding(.horizontal, 6)
                .accessibilityAddTraits(.isHeader)
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

enum SettingsCardLook {
    case glass
    /// A signed-in account.
    case connected
    case danger
}

/// One group of rows in Settings. Its name and its note stand outside the
/// card, as in Settings on the Mac.
struct SettingsCard<Content: View>: View {
    var label: String? = nil
    var note: String? = nil
    var noteColor: Color? = nil
    var look: SettingsCardLook = .glass
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let label {
                Text(label)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
            }
            VStack(alignment: .leading, spacing: 0) { content() }
                .frame(maxWidth: .infinity, alignment: .leading)
                .background { surface }
            if let note {
                Text(note)
                    .font(.system(size: 13))
                    .lineSpacing(2)
                    .foregroundStyle(noteColor.map { AnyShapeStyle($0) } ?? AnyShapeStyle(.secondary))
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 6)
            }
        }
    }

    @ViewBuilder private var surface: some View {
        switch look {
        case .glass: GlassFill()
        case .connected: ConnectedCard(radius: 24)
        case .danger: DangerCard(radius: 24)
        }
    }
}

/// A title with a small line under it.
private struct RowTitle: View {
    let title: String
    let subtitle: String
    var color: Color = .primary

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.system(size: 17))
                .foregroundStyle(color)
            Text(subtitle)
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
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
                .lineLimit(1)
                .layoutPriority(1)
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

/// Where the settings are kept, and the status: a check and "In sync" with an
/// info mark, or a warning and "Not syncing".
private struct CloudStatusRow: View {
    let ok: Bool
    @Binding var showsInfo: Bool
    let detail: String

    var body: some View {
        HStack(spacing: 7) {
            VStack(alignment: .leading, spacing: 2) {
                Text(LocalizedStringKey(SetupText.cloudRow))
                    .font(.system(size: 17))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Text(SetupText.cloudRowNote)
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            // The bubble hangs off the status itself, its arrow at the info mark.
            HStack(spacing: 7) {
                Image(systemName: ok ? "checkmark" : "exclamationmark.triangle.fill")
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
            .fixedSize()
            // To the left of the status: below the row iOS pushes the bubble
            // against the screen edge. The edge is honoured since the iOS 18
            // SDK; before, iOS chose it.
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
        .padding(.horizontal, Space.card)
        .padding(.vertical, Space.rowBand)
        .contentShape(Rectangle())
    }
}

/// A row with a title, a subtitle and a chevron, as in Shortcuts.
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

/// System, Monday or Sunday, as a list like Blocks go to: a tap picks
/// and goes back.
private struct WeekStartPicker: View {
    let model: PhoneModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView {
            GroupCard(note: SettingsText.weekSystemNote) {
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
        .navigationTitle(SettingsText.weekStartsOn)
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
        .navigationTitle(SettingsText.blocksGoTo)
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

/// A row that opens a page in Safari or a new email.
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
                    .foregroundStyle(.primary)
                Spacer()
                Image(systemName: "arrow.up.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            .frame(height: Space.rowHeight)
            .padding(.horizontal, Space.card)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
