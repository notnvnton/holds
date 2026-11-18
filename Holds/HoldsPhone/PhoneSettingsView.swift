import CalendarBridge
import HoldsUI
import SwiftUI

/// Settings as in the approved mockup, built from the same cards and rows
/// as onboarding: one look for every list in the app.
struct PhoneSettingsView: View {
    @Bindable var model: PhoneModel
    @Environment(\.dismiss) private var dismiss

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
                    SettingsSection(
                        label: "Write blocks to",
                        footer: model.isTestTarget || model.targetCalendar == nil
                            ? "Your work account's main calendar. It's the only one colleagues see."
                            : "Test mode: until stage 7 Holds writes only to “\(PhoneModel.testCalendarTitle)”. With this choice it only shows what it would do."
                    ) {
                        NavigationLink {
                            TargetPicker(model: model)
                        } label: {
                            ValueRow(title: model.targetCalendar?.title ?? "Choose", value: model.targetCalendar?.account, chevron: true)
                        }
                        .buttonStyle(.plain)
                        .padding(.horizontal, Space.card)
                        .padding(.vertical, 6)
                        .glassCard()
                    }

                    SettingsSection(label: "Read from") {
                        CalendarChecklist(
                            calendars: model.sourceChoices,
                            isOn: { model.sourceIDs.contains($0.id) },
                            toggle: { model.toggleSource($0.id) }
                        )
                    }

                    SettingsSection(label: "Block name", footer: "Never copied: titles, notes, locations, guests.") {
                        TextField("Busy 🔒", text: $model.titleDraft)
                            .font(.system(size: 17))
                            .padding(.horizontal, Space.card)
                            .frame(height: 52)
                            .glassCard()
                            .submitLabel(.done)
                            .onSubmit { model.commitTitle() }
                    }

                    SettingsSection(label: "Don't block time for") {
                        SkipRules(model: model)
                    }

                    SettingsSection(
                        label: "Sync",
                        footer: "Holds updates when you open it, and in the background when iOS allows. iOS sets that pace."
                    ) {
                        VStack(spacing: 0) {
                            ValueRow(title: "Last updated",
                                     value: model.engine?.lastPassAt?.formatted(date: .omitted, time: .shortened) ?? "Not yet")
                                .padding(.horizontal, Space.card)
                            RowDivider()
                            Button {
                                model.syncNow()
                            } label: {
                                Text("Sync now")
                                    .font(.system(size: 17))
                                    .foregroundStyle(Tone.link)
                                    .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .disabled(model.engine == nil || model.isPaused)
                            .padding(.horizontal, Space.card)
                            RowDivider()
                            Toggle("Pause", isOn: Binding(get: { model.isPaused }, set: { model.setPaused($0) }))
                                .font(.system(size: 17))
                                .tint(Tone.toggle)
                                .padding(.horizontal, Space.card)
                                .frame(minHeight: 52)
                        }
                        .glassCard()
                    }

                    SettingsSection(
                        footer: model.isTestTarget
                            ? "Removes every Holds block from \(targetTitle), including the ones Holds placed from your other devices. Your own events stay."
                            : "Available for “\(PhoneModel.testCalendarTitle)” only until stage 7."
                    ) {
                        Button {
                            model.prepareRemoveAll()
                        } label: {
                            Text("Remove all blocks")
                                .font(.system(size: 17))
                                .foregroundStyle(HoldsPalette.deleteRed)
                                .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
                                .padding(.horizontal, Space.card)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .glassCard()
                        .disabled(!model.isTestTarget)
                        .opacity(model.isTestTarget ? 1 : 0.5)
                    }
                }
                .padding(.horizontal, Space.screen)
                .padding(.vertical, 24)
            }
            .scrollIndicators(.hidden)
            .background(HoldsBackground())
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
        .preferredColorScheme(.dark)
    }
}

/// A label above a card and a note below it, as in onboarding.
private struct SettingsSection<Content: View>: View {
    var label: String? = nil
    var footer: String? = nil
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: Space.label) {
            if let label { SectionLabel(text: label) }
            content()
            if let footer {
                Text(footer)
                    .font(.system(size: 13))
                    .lineSpacing(2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    
            }
        }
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
        .frame(minHeight: 52)
        .contentShape(Rectangle())
    }
}

/// The work calendar, chosen with the same card as onboarding step 1.
private struct TargetPicker: View {
    let model: PhoneModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView {
            SettingsSection(footer: "Pick the main calendar of your work account. Holds adds its blocks there and never touches anything else.") {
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
