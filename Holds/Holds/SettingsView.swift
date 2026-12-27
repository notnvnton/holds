import AppKit
import Combine
import Foundation
import GoogleCalendar
import HoldsUI
import SwiftUI
import SyncCore

struct SettingsView: View {
    @Bindable var model: AppModel
    @State private var titleDraft = ""
    /// "Copied" on the log button for two seconds.
    @State private var logCopied = false

    private var workTitle: String {
        model.workTitle
    }

    private var removeTitle: String {
        WorkAccountText.removeQuestion(model.removeCount ?? 0, from: workTitle)
    }

    @State private var fold = CalendarFold()
    @State private var hostWindow: NSWindow?

    private var personalChoices: [CalendarInfo] {
        model.calendars.filter { $0.id != model.targetID }
    }

    private var foldRows: CalendarFold.Rows {
        fold.rows(personalChoices.map(\.id), ticked: model.sourceIDs)
    }

    /// The account in the list of work calendars: no calendar has this id.
    private static let accountTag = "holds.google.account"

    private func pickWorkCalendar(_ tag: String) {
        if tag == Self.accountTag {
            guard !model.worksOnlyInGoogle else { return }
            Task { await model.findWorkCalendar(byHand: true) }
        } else {
            model.setTarget(tag.isEmpty ? nil : tag)
        }
    }

    /// The name typed differs from the one colleagues see.
    private var titleUnsaved: Bool {
        let typed = titleDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        return !typed.isEmpty && typed != model.blockTitle
    }

    var body: some View {
        Form {
            // A build without a Google client has no accounts.
            if model.google.isAvailable {
                AccountsSection(model: model)
            }
            if model.access != .granted {
                noAccess
            } else {
                workCalendar
                personalCalendars
                newPlans
                blocks
                notifications
                look
                dangerZone
                helpSection
            }
        }
        .formStyle(.grouped)
        .toggleStyle(.switch)
        // Every switch in sage.
        .tint(HoldsPalette.rgb(111, 168, 153))
        .frame(width: 480)
        .frame(minHeight: 560)
        .onAppear { titleDraft = model.blockTitle }
        // The system may keep this view alive after the window closes.
        .background(WindowReader { hostWindow = $0 })
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.willCloseNotification)) { note in
            if let hostWindow, note.object as? NSWindow === hostWindow {
                fold = CalendarFold()
                // A name never saved is not shown as if it were.
                titleDraft = model.blockTitle
            }
        }
        // A new name can come from the iPhone (build 6G).
        .onChange(of: model.blockTitle) { _, title in titleDraft = title }
        .alert(WorkAccountText.signOutTitle, isPresented: $model.asksToSignOut) {
            Button(WorkAccountText.removeAndSignOut, role: .destructive) { model.removeBlocksAndSignOut() }
            Button(WorkAccountText.keepAndSignOut) { model.signOut() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(WorkAccountText.signOutText(AppModel.deviceName))
        }
        .alert(removeTitle, isPresented: Binding(
            get: { model.removeCount != nil },
            set: { if !$0 { model.cancelRemoveAll() } }
        )) {
            if (model.removeCount ?? 0) > 0 {
                Button("Remove", role: .destructive) { model.removeAll() }
                Button("Cancel", role: .cancel) { model.cancelRemoveAll() }
            } else {
                Button("OK", role: .cancel) { model.cancelRemoveAll() }
            }
        } message: {
            if (model.removeCount ?? 0) > 0 {
                Text(SettingsText.removeWarning(from: workTitle))
            }
        }
        // Closed only by its own buttons, so a new question is never lost.
        .sheet(item: Binding(get: { model.sourceQuestion }, set: { _ in })) { question in
            SourceQuestionSheet(model: model, question: question)
        }
        .sheet(item: Binding(get: { model.turnOffQuestion }, set: { if $0 == nil { model.cancelTurnOff() } })) { question in
            NewPlanChoices(model: model, question: question,
                           pick: { model.answerTurnOff($0) }, cancel: { model.cancelTurnOff() })
                .padding(22)
                .frame(width: 380)
        }
    }
}

// MARK: The sections

private extension SettingsView {
    /// "Calendars" stands over the account, or over the first group without one.
    @ViewBuilder var calendarsTitle: some View {
        if !model.google.isAvailable { SettingsTitle(SettingsText.calendars) }
    }

    var noAccess: some View {
        Section {
            Text("Holds needs full access to your calendars to read your plans and add blocks.")
            Button("Open Privacy Settings") { model.openPrivacySettings() }
            Button("Try again") { Task { await model.requestAccess() } }
        } header: {
            calendarsTitle
        }
    }

    // MARK: Calendars

    var workCalendar: some View {
        Section {
            Picker(SettingsText.blocksGoTo, selection: Binding(
                get: { model.worksOnlyInGoogle ? Self.accountTag : model.targetCalendar?.id ?? "" },
                set: { pickWorkCalendar($0) }
            )) {
                Text("Choose…").tag("")
                if model.showsAccountChoice {
                    Text([WorkAccountText.google, model.google.signedInAddress].compactMap { $0 }.joined(separator: " · "))
                        .tag(Self.accountTag)
                }
                ForEach(model.calendars.filter(\.isWritable)) { calendar in
                    Text("\(calendar.title) (\(calendar.account))").tag(calendar.id)
                }
            }
            .disabled(model.isFindingWorkCalendar)
            if model.blocksWait {
                HStack {
                    VStack(alignment: .leading) {
                        Text(WorkAccountText.ready(model.plansToBlock))
                        Text(WorkAccountText.colleaguesSee(model.blockTitle))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button(WorkAccountText.addBlocks(model.plansToBlock)) { model.allowBlocks() }
                        .buttonStyle(HoldsButtonStyle(fill: false, compact: true))
                }
            }
        } header: {
            calendarsTitle
        } footer: {
            if model.isFindingWorkCalendar {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    SettingsNote(WorkAccountText.finding)
                }
            } else if let warning = model.targetWarning {
                SettingsNote(warning, color: HoldsPalette.amber)
            } else {
                SettingsNote(model.workCalendarNote ?? SettingsText.blocksGoToNote)
            }
        }
    }

    var personalCalendars: some View {
        Section {
            let rows = foldRows
            ForEach(rows.shown.compactMap { id in personalChoices.first { $0.id == id } }) { calendar in
                Toggle(isOn: Binding(
                    get: { model.sourceIDs.contains(calendar.id) },
                    set: {
                        fold.hold(personalChoices.map(\.id), ticked: model.sourceIDs)
                        model.setSource(calendar.id, on: $0)
                    }
                )) {
                    VStack(alignment: .leading) {
                        Text(calendar.title)
                        Text(calendar.account)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            if rows.hasRow {
                Button {
                    withAnimation(.easeInOut(duration: 0.28)) { fold.toggle(ticked: model.sourceIDs) }
                } label: {
                    HStack {
                        Text(CalendarFold.title(hidden: rows.hidden))
                        Spacer()
                        Image(systemName: "chevron.down")
                            .font(.system(size: 11, weight: .semibold))
                            .rotationEffect(.degrees(fold.isOpen ? 180 : 0))
                    }
                    .foregroundStyle(HoldsPalette.rgb(111, 168, 153))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            // Sources with no calendar on this Mac.
            ForEach(model.unlinkedSources, id: \.key) { entry in
                UnlinkedSourceRow(model: model, entry: entry)
            }
        } header: {
            SettingsLabel(SettingsText.personalCalendars)
        }
    }

    @ViewBuilder var newPlans: some View {
        if model.showsNewPlans {
            Section {
                Picker(NewPlanText.row, selection: Binding(
                    get: { model.newPlanCalendar?.id ?? "" },
                    set: { if !$0.isEmpty { model.chooseNewPlans($0) } }
                )) {
                    if model.newPlanCalendar == nil { Text("\(NewPlanText.choose)…").tag("") }
                    ForEach(model.creatableCalendars) { calendar in
                        Text("\(calendar.title) (\(calendar.account))").tag(calendar.id)
                    }
                }
            } footer: {
                SettingsNote(model.newPlanNote, color: model.missingNewPlanTitle == nil ? nil : HoldsPalette.amber)
            }
        }
    }

    // MARK: Blocks

    @ViewBuilder var blocks: some View {
        Section {
            TextField(SettingsText.blockName, text: $titleDraft)
                .onSubmit {
                    model.setBlockTitle(titleDraft)
                    titleDraft = model.blockTitle
                }
        } header: {
            SettingsTitle(SettingsText.blocks)
        } footer: {
            SettingsNote(titleUnsaved ? SettingsText.blockNameUnsaved : SettingsText.blockNameNote)
        }
        Section {
            Toggle(SettingsText.allDay, isOn: Binding(get: { model.skipAllDay }, set: { model.setSkip(allDay: $0) }))
            Toggle(SettingsText.free, isOn: Binding(get: { model.skipFree }, set: { model.setSkip(free: $0) }))
            Toggle(SettingsText.declined, isOn: Binding(get: { model.skipDeclined }, set: { model.setSkip(declined: $0) }))
        } header: {
            SettingsLabel(SettingsText.dontBlock)
        }
        Section {
            Picker("Check for changes every", selection: Binding(
                get: { model.timerMinutes },
                set: { model.setTimer($0) }
            )) {
                ForEach(AppModel.timerChoices, id: \.self) { minutes in
                    Text("\(minutes) min").tag(minutes)
                }
            }
        } footer: {
            SettingsNote("Changes on this Mac show up in seconds. This is for changes from your other devices.")
        }
    }

    // MARK: Notifications

    @ViewBuilder var notifications: some View {
        if model.worksOnlyInGoogle {
            let refused = model.notifiesMeetings && model.notificationsRefused
            Section {
                Toggle(SettingsText.notifyMeetings, isOn: Binding(
                    get: { model.notifiesMeetings },
                    set: { on in Task { await model.setNotifiesMeetings(on) } }
                ))
                if refused {
                    Button("Open System Settings…") { model.openNotificationSettings() }
                }
            } header: {
                SettingsTitle(SettingsText.notifications)
            } footer: {
                SettingsNote(SettingsText.notifyNote(refused: refused, on: AppModel.deviceName),
                             color: refused ? HoldsPalette.amber : nil)
            }
        }
        Section {
            Toggle(SettingsText.showReminders, isOn: Binding(
                get: { model.showReminders },
                set: { on in Task { await model.setShowReminders(on) } }
            ))
            if model.remindersBlocked {
                Button("Open System Settings…") { model.openRemindersPrivacy() }
            }
        } header: {
            if !model.worksOnlyInGoogle { SettingsTitle(SettingsText.notifications) }
        } footer: {
            SettingsNote(SettingsText.remindersNote(blocked: model.remindersBlocked, on: AppModel.deviceName),
                         color: model.remindersBlocked ? HoldsPalette.amber : nil)
        }
    }

    // MARK: Look

    var look: some View {
        Section {
            Picker(SettingsText.weekStartsOn, selection: Binding(
                get: { model.weekStart },
                set: { model.setWeekStart($0) }
            )) {
                ForEach(WeekStart.allCases) { start in
                    Text(start.title).tag(start)
                }
            }
            .pickerStyle(.menu)
            .help(SettingsText.weekSystemNote)
            Toggle(isOn: Binding(
                get: { model.showWeekNumbers },
                set: { model.setShowWeekNumbers($0) }
            )) {
                Text(SettingsText.weekNumbers)
                Text(SettingsText.weekNumbersNote)
            }
            Toggle(isOn: Binding(
                get: { model.keepInDock },
                set: { model.setKeepInDock($0) }
            )) {
                Text("Keep in Dock")
                Text("With today’s date, also when the window is closed")
            }
            Toggle(isOn: Binding(
                get: { model.dayLeadingZero },
                set: { model.setDayLeadingZero($0) }
            )) {
                Text("Leading zero on the Dock date")
                Text("05 instead of 5")
            }
            Toggle("Open at login", isOn: Binding(
                get: { model.launchAtLogin },
                set: { model.setLaunchAtLogin($0) }
            ))
            if let message = model.setupMessage {
                Text(message).foregroundStyle(.red)
            }
        } header: {
            SettingsTitle(SettingsText.look)
        }
    }

    // MARK: Danger Zone

    var dangerZone: some View {
        Section {
            VStack(spacing: 8) {
                if model.settingsSyncedAt != nil {
                    CloudRow(model: model)
                    if !model.cloudAvailable {
                        Button("Open System Settings…") { model.openICloudSettings() }
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    Divider()
                }
                HStack {
                    VStack(alignment: .leading) {
                        Text(SettingsText.removeAll)
                        Text(SettingsText.removeNote(message: model.removeMessage, hasWorkCalendar: model.hasWorkCalendar))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer()
                    if model.isRemoving { ProgressView().controlSize(.small) }
                    Button("Remove All…", role: .destructive) { model.prepareRemoveAll() }
                        .foregroundStyle(HoldsPalette.danger)
                        .disabled(!model.hasWorkCalendar || model.isRemoving)
                }
            }
            .padding(.vertical, 8)
            .padding(.horizontal, 10)
            .background(DangerCard(radius: 7))
        } header: {
            SettingsTitle(SettingsText.dangerZone, color: HoldsPalette.danger)
        } footer: {
            if model.settingsSyncedAt != nil {
                SettingsNote(model.cloudAvailable ? SetupText.cloudNote : SetupText.cloudOffNote(here: AppModel.deviceName))
            }
        }
    }

    // MARK: Help

    var helpSection: some View {
        Section {
            HStack {
                VStack(alignment: .leading) {
                    Text("Sync log")
                    Text("When blocks look wrong, copy it and send it to support")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button(logCopied ? "Copied" : "Copy log") {
                    model.copySyncLog()
                    logCopied = true
                    Task {
                        try? await Task.sleep(for: .seconds(2))
                        logCopied = false
                    }
                }
            }
            HStack {
                Text("\(SettingsText.version) \(HoldsLinks.version())")
                Spacer()
                Button("Check for Updates…") { Updater.shared.checkForUpdates() }
            }
            Link(destination: HoldsLinks.support) { LinkRow(title: SettingsText.support) }
            Link(destination: HoldsLinks.privacy) { LinkRow(title: SettingsText.privacy) }
        } header: {
            SettingsTitle(SettingsText.help)
        }
    }
}

// MARK: Pieces

/// The name of a section of Settings, over its first group.
struct SettingsTitle: View {
    let text: String
    var color: Color = .primary

    init(_ text: String, color: Color = .primary) {
        self.text = text
        self.color = color
    }

    var body: some View {
        Text(text)
            .font(.system(size: 16, weight: .bold))
            .foregroundStyle(color)
            .padding(.top, 6)
    }
}

/// The name of one group inside a section.
private struct SettingsLabel: View {
    let text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(.system(size: 11.5, weight: .semibold))
            .foregroundStyle(.secondary)
    }
}

/// One short sentence under a group.
private struct SettingsNote: View {
    let text: String
    var color: Color?

    init(_ text: String, color: Color? = nil) {
        self.text = text
        self.color = color
    }

    var body: some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(color.map { AnyShapeStyle($0) } ?? AnyShapeStyle(.secondary))
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A row in Help that opens a page or an email.
private struct LinkRow: View {
    let title: String

    var body: some View {
        HStack {
            Text(title)
                .foregroundStyle(.primary)
            Spacer()
            Image(systemName: "arrow.up.right")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .contentShape(Rectangle())
    }
}
