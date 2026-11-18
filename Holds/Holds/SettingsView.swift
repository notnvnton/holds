import SwiftUI

struct SettingsView: View {
    let model: AppModel
    @State private var titleDraft = ""

    var body: some View {
        Form {
            if model.access != .granted {
                Section {
                    Text("Holds needs full access to your calendars to read your plans and add blocks.")
                    Button("Open Privacy Settings") { model.openPrivacySettings() }
                    Button("Try again") { Task { await model.requestAccess() } }
                }
            } else {
                Section("Work calendar") {
                    Picker("Add blocks to", selection: Binding(
                        get: { model.targetID ?? "" },
                        set: { model.setTarget($0.isEmpty ? nil : $0) }
                    )) {
                        Text("Choose…").tag("")
                        ForEach(model.calendars.filter(\.isWritable)) { calendar in
                            Text("\(calendar.title) (\(calendar.account))").tag(calendar.id)
                        }
                    }
                    Text("Until Holds replaces your n8n sync, blocks are written only to a calendar named “\(AppModel.testCalendarTitle)”. Any other choice runs as a dry run.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Section("Personal calendars") {
                    ForEach(model.calendars.filter { $0.id != model.targetID }) { calendar in
                        Toggle(isOn: Binding(
                            get: { model.sourceIDs.contains(calendar.id) },
                            set: { model.setSource(calendar.id, on: $0) }
                        )) {
                            VStack(alignment: .leading) {
                                Text(calendar.title)
                                Text(calendar.account)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }

                Section("Block") {
                    TextField("Block name", text: $titleDraft)
                        .onSubmit { model.setBlockTitle(titleDraft) }
                    Text("Colleagues see this name and the time, nothing else from your calendar. Press Return to apply.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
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
            }
        }
        .formStyle(.grouped)
        .frame(width: 480)
        .frame(minHeight: 560)
        .onAppear { titleDraft = model.blockTitle }
    }
}
