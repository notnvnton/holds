import AppKit
import AuthenticationServices
import GoogleCalendar
import HoldsUI
import SwiftUI

// Build 10A.1, mockups S10Login4 (screen 10) and S10Login3 (screens 9, 10 and
// 12, "ok" Anton 2026-11-29): the Google account on the Mac. The same states
// and words as on iPhone (GoogleViews.swift there).

extension AppModel {
    /// Google's page in the system's sign-in window. Holds is a menu bar app,
    /// so it comes to the front first.
    func signInToGoogle() {
        NSApp.activate()
        let web = WebSignIn {
            NSApp.keyWindow ?? NSApp.windows.first(where: \.isVisible) ?? ASPresentationAnchor()
        }
        Task {
            await google.signIn(window: web.run(url:callbackScheme:))
            await signInFinished()
        }
    }
}

/// The first section of Settings. Hidden in a build without a Google client.
struct AccountsSection: View {
    let model: AppModel

    private var google: GoogleAccount { model.google }
    private func signIn() { model.signInToGoogle() }

    var body: some View {
        Section {
            switch google.status {
            case .signedIn(let account):
                // Mockup S10eAccounts: a matte sage card inside the row.
                HStack(spacing: 10) {
                    AccountBadge(ringed: true)
                    AccountLines(title: "Google", detail: account, isAddress: true, checked: true,
                                 warning: pathWarning)
                    Spacer()
                    if model.isRemoving { ProgressView().controlSize(.small) }
                    Button("Sign Out…") { model.requestSignOut() }
                        .buttonStyle(HoldsButtonStyle(fill: false, compact: true))
                        .disabled(model.isRemoving)
                }
                .padding(.vertical, 6)
                .padding(.horizontal, 10)
                .background(ConnectedCard(radius: 7))
                .transition(.opacity)
            case .expired:
                HStack(spacing: 10) {
                    AccountBadge()
                    AccountLines(title: "Google", detail: "Signed out by Google", detailColor: HoldsPalette.amber)
                    Spacer()
                    Button("Sign In Again…", action: signIn)
                }
            case .signedOut, .signingIn, .unavailable:
                HStack {
                    AccountLines(title: "Calendars on this Mac", detail: "The easy way. Nothing to sign in to.")
                    Spacer()
                    Image(systemName: "checkmark")
                        .foregroundStyle(HoldsPalette.rgb(111, 168, 153))
                }
                HStack {
                    AccountLines(title: "Sign in for more", detail: "Move meetings and answer invitations.")
                    Spacer()
                    if google.status == .signingIn {
                        ProgressView().controlSize(.small)
                    }
                    Button(action: signIn) {
                        HStack(spacing: 6) {
                            AccountBadge(size: 16)
                            Text("Google")
                        }
                    }
                    .disabled(google.status == .signingIn)
                }
            }
        } header: {
            Text("Accounts")
        } footer: {
            // Mockup S10eAccounts: the words under the group, not a row in it.
            VStack(alignment: .leading, spacing: 4) {
                if let message = google.message ?? model.signOutNote {
                    Text(message)
                        .foregroundStyle(.red)
                }
                Text(note)
                    .foregroundStyle(.secondary)
            }
            .font(.caption)
            .fixedSize(horizontal: false, vertical: true)
        }
        .animation(.easeInOut(duration: 0.28), value: google.status)
        .animation(.easeInOut(duration: 0.28), value: google.blockPath)
    }

    /// An amber line under the address when blocks can't go into Google.
    private var pathWarning: String? {
        switch google.blockPath {
        case .notAnswering: return "Google isn’t answering"
        case .otherAccount: return "Not your work calendar"
        case .device, .google: return nil
        }
    }

    /// Without a work calendar on this device nothing takes over from Google.
    private var aloneNote: String {
        guard google.signedInAddress != nil else { return WorkAccountText.aloneSignedOut }
        switch google.blockPath {
        case .notAnswering: return WorkAccountText.aloneNotAnswering
        case .otherAccount: return WorkAccountText.aloneOtherAccount
        case .device, .google: return WorkAccountText.aloneWorking
        }
    }

    private var note: String {
        if model.worksOnlyInGoogle { return aloneNote }
        switch google.status {
        case .signedIn:
            // Which way blocks go right now.
            switch google.blockPath {
            case .google:
                return "Holds puts your blocks straight into Google. Calendars on this Mac always work."
            case .notAnswering:
                return "Holds blocks through this Mac for now and goes back to Google when it answers."
            case .otherAccount:
                return "This isn’t the Google account of your work calendar, so Holds blocks through this Mac. "
                    + "Sign out, then sign in with your work account."
            case .device:
                return "Calendars on this Mac always work. Accounts let you move meetings and answer invitations."
            }
        case .expired:
            return "Blocks keep working through this Mac. Until you sign in again, meetings open in Calendar."
        default:
            return "Each account needs its own sign-in."
        }
    }
}

/// The only way to the work calendar is gone. Stays until it is back.
struct WorkCutOffCard: View {
    let signIn: () -> Void
    let pick: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(HoldsPalette.amber)
                    .accessibilityHidden(true)
                Text(WorkAccountText.cutOffTitle)
                    .font(.system(size: 12, weight: .semibold))
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text(WorkAccountText.cutOffText)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Button(action: signIn) { Text(WorkAccountText.signIn).frame(maxWidth: .infinity) }
                .buttonStyle(HoldsButtonStyle(fill: false, compact: true))
            Button(action: pick) { Text(WorkAccountText.pickCalendar(AppModel.deviceName)).frame(maxWidth: .infinity) }
                .buttonStyle(HoldsButtonStyle(fill: false, compact: true))
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.06)))
    }
}

/// Mockup S10Login3, screen 12: above the bottom row of the menu bar window.
struct GoogleSignedOutCard: View {
    let signIn: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Google signed you out")
                .font(.system(size: 12, weight: .semibold))
            Text("Blocks still work through this Mac. Sign in again to move meetings and answer invitations here.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Button("Sign In Again…", action: signIn)
                .buttonStyle(HoldsButtonStyle(fill: false, compact: true))
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.06)))
    }
}

/// A plain round "G". Google's own sign-in mark only with its brand rules,
/// which are not checked yet (mockup S10Login, 2026-11-29).
private struct AccountBadge: View {
    var size: CGFloat = 22
    /// A sage ring: this account is signed in (mockup S10eAccounts).
    var ringed = false
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Text("G")
            .font(.system(size: size * 0.5, weight: .semibold))
            .frame(width: size, height: size)
            .background(Circle().fill(Color.primary.opacity(0.12)))
            .overlay {
                if ringed { Circle().strokeBorder(HoldsPalette.connected(scheme), lineWidth: 1) }
            }
            .accessibilityHidden(true)
    }
}

private struct AccountLines: View {
    let title: String
    let detail: String
    var detailColor: Color? = nil
    /// An address stays on one line and loses its middle if it must.
    /// Any other line wraps, so no sentence is cut (10A.1, iPhone 15:41:
    /// "Move meetings a…answer invitations.").
    var isAddress = false
    /// A sage check after the title: signed in (mockup S10eAccounts).
    var checked = false
    /// A second line in amber, for something to fix.
    var warning: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: 5) {
                Text(title)
                if checked { ConnectedCheck(size: 11) }
            }
            Text(detail)
                .font(.caption)
                .foregroundStyle(detailColor.map { AnyShapeStyle($0) } ?? AnyShapeStyle(.secondary))
                .lineLimit(isAddress ? 1 : nil)
                .truncationMode(.middle)
                .fixedSize(horizontal: false, vertical: !isAddress)
            if let warning {
                Text(warning)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(HoldsPalette.amber)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
