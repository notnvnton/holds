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
    /// "Copied" on the log button for two seconds (build D1).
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

    var body: some View {
        Form {
            // Build 10A.1, mockup S10Login4 (10): accounts first, as on iPhone.
            // A build without a Google client has no such section.
            if model.google.isAvailable {
                AccountsSection(model: model)
            }
            if model.access != .granted {
                Section {
                    Text("Holds needs full access to your calendars to read your plans and add blocks.")
                    Button("Open Privacy Settings") { model.openPrivacySettings() }
                    Button("Try again") { Task { await model.requestAccess() } }
                }
            } else {
                Section("Work calendar") {
                    Picker("Add blocks to", selection: Binding(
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
                    if model.isFindingWorkCalendar {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text(WorkAccountText.finding)
                        }
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    } else if let warning = model.targetWarning {
                        Text(warning)
                            .font(.caption)
                            .foregroundStyle(HoldsPalette.amber)
                            .fixedSize(horizontal: false, vertical: true)
                    } else if let note = model.workCalendarNote {
                        Text(note)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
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
                }

                Section("Personal calendars") {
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
                    // Build 6V, mockup S6Mac: sources with no calendar here.
                    ForEach(model.unlinkedSources, id: \.key) { entry in
                        UnlinkedSourceRow(model: model, entry: entry)
                    }
                }

                if model.showsNewPlans {
                    Section(NewPlanText.section) {
                        Picker(NewPlanText.row, selection: Binding(
                            get: { model.newPlanCalendar?.id ?? "" },
                            set: { if !$0.isEmpty { model.chooseNewPlans($0) } }
                        )) {
                            if model.newPlanCalendar == nil { Text("\(NewPlanText.choose)…").tag("") }
                            ForEach(model.creatableCalendars) { calendar in
                                Text("\(calendar.title) (\(calendar.account))").tag(calendar.id)
                            }
                        }
                        Text(model.newPlanNote)
                            .font(.caption)
                            .foregroundStyle(model.missingNewPlanTitle == nil ? AnyShapeStyle(.secondary) : AnyShapeStyle(HoldsPalette.amber))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                // Build 6G, mockup S6Mac: after the calendars, as on iPhone.
                if model.settingsSyncedAt != nil {
                    CloudSection(model: model)
                }

                // Build 6D, mockup S6dMacReminders: the same card as on iPhone,
                // after the personal calendars.
                Section("Reminders") {
                    Toggle("Show reminders", isOn: Binding(
                        get: { model.showReminders },
                        set: { on in Task { await model.setShowReminders(on) } }
                    ))
                    .toggleStyle(.switch)
                    if model.remindersBlocked {
                        Text("Holds can't open Reminders. Allow it in System Settings and the reminders show up.")
                            .font(.caption)
                            .foregroundStyle(HoldsPalette.amber)
                        Button("Open System Settings…") { model.openRemindersPrivacy() }
                    } else {
                        Text("Reminders with a time appear in the menu bar and the window. Only you see them: Holds never blocks time for them. Turning this on asks for access to Reminders.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                Section("Block") {
                    TextField("Block name", text: $titleDraft)
                        .onSubmit { model.setBlockTitle(titleDraft) }
                    Text("Colleagues see this name and the time, nothing else from your calendar. Press Return to apply.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                // The same button and question as on iPhone.
                Section {
                    HStack {
                        VStack(alignment: .leading) {
                            Text("Remove all blocks")
                            Text("Takes every Holds block out of \(workTitle), also the ones from your other devices. Your own events stay.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer()
                        if model.isRemoving { ProgressView().controlSize(.small) }
                        Button("Remove All…", role: .destructive) { model.prepareRemoveAll() }
                            .foregroundStyle(HoldsPalette.deleteRed)
                            .disabled(!model.hasWorkCalendar || model.isRemoving)
                    }
                    if let message = model.removeMessage {
                        Text(message)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                Section("Updates") {
                    Picker("Check for changes from other devices every", selection: Binding(
                        get: { model.timerMinutes },
                        set: { model.setTimer($0) }
                    )) {
                        ForEach(AppModel.timerChoices, id: \.self) { minutes in
                            Text("\(minutes) min").tag(minutes)
                        }
                    }
                    Text("Changes made on this Mac show up in seconds. Changes made on other devices arrive with the next check.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                // Build M, mockup WinMonth: week numbers only in Month; the
                // first day of the week for Month, Week and the small month.
                Section("Calendar window") {
                    Toggle(isOn: Binding(
                        get: { model.showWeekNumbers },
                        set: { model.setShowWeekNumbers($0) }
                    )) {
                        Text("Show week numbers")
                        Text("In Month")
                    }
                    .toggleStyle(.switch)
                    Picker(selection: Binding(
                        get: { model.weekStart },
                        set: { model.setWeekStart($0) }
                    )) {
                        ForEach(WeekStart.allCases) { start in
                            Text(start.title).tag(start)
                        }
                    } label: {
                        Text("Week starts on")
                        Text("System follows Language & Region")
                    }
                    .pickerStyle(.menu)
                }

                Section {
                    Toggle("Keep in Dock", isOn: Binding(
                        get: { model.keepInDock },
                        set: { model.setKeepInDock($0) }
                    ))
                    Text("Holds stays in the Dock with today's date, also when its window is closed. Off: the Dock icon shows only while the window is open.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Toggle("Leading zero on the Dock date", isOn: Binding(
                        get: { model.dayLeadingZero },
                        set: { model.setDayLeadingZero($0) }
                    ))
                    Text("Shows 05 instead of 5 on the first nine days of the month.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Toggle("Open at login", isOn: Binding(
                        get: { model.launchAtLogin },
                        set: { model.setLaunchAtLogin($0) }
                    ))
                    if let message = model.setupMessage {
                        Text(message).foregroundStyle(.red)
                    }
                }

                // Build D1 (mockup S6gMacQuit): the sync log, moved here from
                // the menu bar's Activity. Kept for support (release 1.0).
                Section("Help") {
                    HStack {
                        Text("Sync log")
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
                    Text("The last 100 sync steps on this Mac. When blocks look wrong, copy them and send them to support.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                // Release 1.0 (12), mockup SReleaseLinks: version, updates,
                // privacy policy and support, the same links as on iPhone.
                Section("About") {
                    HStack {
                        Text(HoldsLinks.versionLine().replacingOccurrences(of: "Holds ", with: "Version "))
                        Spacer()
                        Button("Check for Updates…") { Updater.shared.checkForUpdates() }
                    }
                    Link(destination: HoldsLinks.privacy) { LinkRow(title: "Privacy Policy") }
                    Link(destination: HoldsLinks.support) { LinkRow(title: "Support") }
                    Text("Holds looks for a new version once a day and asks before it installs one.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
        // Every switch in sage, as in the mockup WinMonth (Anton 2026-11-28:
        // all of them, not only the new one).
        .tint(HoldsPalette.rgb(111, 168, 153))
        .frame(width: 480)
        .frame(minHeight: 560)
        .onAppear { titleDraft = model.blockTitle }
        // The system may keep this view alive after the window closes.
        .background(WindowReader { hostWindow = $0 })
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.willCloseNotification)) { note in
            if let hostWindow, note.object as? NSWindow === hostWindow { fold = CalendarFold() }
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
                Text("Your own events stay untouched. If Holds still runs on another device, that device adds its blocks back.")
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

/// A row in About that opens a page or an email (release 1.0, 12).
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
