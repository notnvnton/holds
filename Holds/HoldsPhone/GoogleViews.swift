import AuthenticationServices
import GoogleCalendar
import HoldsUI
import SwiftUI
import UIKit

// Build 10A.1, mockups S10Login4 (screen 1) and S10Login3 (screens 5, 5b and
// 8, "ok" Anton 2026-11-29): the Google account on iPhone. The same states
// and words as on the Mac (AccountsViews.swift there).

extension PhoneModel {
    /// Google's page in the system's sign-in window, over the screen in front.
    func signInToGoogle() {
        let web = WebSignIn {
            let windows = UIApplication.shared.connectedScenes
                .compactMap { $0 as? UIWindowScene }
                .flatMap(\.windows)
            return windows.first(where: \.isKeyWindow) ?? windows.first ?? ASPresentationAnchor()
        }
        Task { await google.signIn(window: web.run(url:callbackScheme:)) }
    }
}

/// The first card of Settings. Hidden in a build without a Google client.
struct AccountsCard: View {
    let google: GoogleAccount
    let signIn: () -> Void

    var body: some View {
        GroupCard(label: "Accounts", note: google.message ?? note, noteColor: google.message == nil ? nil : .red) {
            switch google.status {
            case .signedIn(let account):
                // Mockup S10eAccounts: a matte sage card inside the group.
                HStack(spacing: 12) {
                    AccountBadge(size: 32, ringed: true)
                    AccountLines(title: "Google", detail: account, isAddress: true, checked: true,
                                 warning: pathWarning)
                    Spacer(minLength: 8)
                    Button("Sign Out") { google.signOut() }
                        .font(.system(size: 17))
                        .foregroundStyle(Tone.link)
                        .buttonStyle(.plain)
                }
                .padding(.horizontal, Space.card - 6)
                .padding(.vertical, Space.rowBand)
                .background(ConnectedCard(radius: 16))
                .padding(6)
                .transition(.opacity)
            case .expired:
                HStack(spacing: 12) {
                    AccountBadge()
                    AccountLines(title: "Google", detail: "Signed out by Google", detailColor: HoldsPalette.amber)
                    Spacer(minLength: 8)
                }
                .padding(.horizontal, Space.card)
                .padding(.vertical, Space.rowBand)
                RowDivider()
                SourceActionRow(title: "Sign In Again", color: Tone.link, action: signIn)
            case .signedOut, .signingIn, .unavailable:
                HStack(spacing: 12) {
                    AccountLines(title: "Calendars on this iPhone", detail: "The easy way. Nothing to sign in to.")
                    Spacer(minLength: 8)
                    Image(systemName: "checkmark")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Tone.sage)
                }
                .padding(.horizontal, Space.card)
                .padding(.vertical, Space.rowBand)
                RowDivider()
                HStack(spacing: 12) {
                    AccountLines(title: "Sign in for more", detail: "Move meetings and answer invitations.")
                    Spacer(minLength: 8)
                    if google.status == .signingIn {
                        ProgressView()
                    } else {
                        Button(action: signIn) {
                            HStack(spacing: 6) {
                                AccountBadge(size: 18)
                                Text("Google").font(.system(size: 15, weight: .medium))
                            }
                            .padding(.horizontal, 12)
                            .frame(height: 32)
                            .background(Capsule().fill(Ink.primary.opacity(0.08)))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, Space.card)
                .padding(.vertical, Space.rowBand)
            }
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

    private var note: String {
        switch google.status {
        case .signedIn:
            // Which way blocks go right now.
            switch google.blockPath {
            case .google:
                return "Holds puts your blocks straight into Google. Calendars on this iPhone always work."
            case .notAnswering:
                return "Holds blocks through this iPhone for now and goes back to Google when it answers."
            case .otherAccount:
                return "This isn’t the Google account of your work calendar, so Holds blocks through this iPhone. "
                    + "Sign out, then sign in with your work account."
            case .device:
                return "Calendars on this iPhone always work. Accounts let you move meetings and answer invitations."
            }
        case .expired:
            return "Blocks keep working through this iPhone. Until you sign in again, meetings open in Calendar."
        default:
            return "Each account needs its own sign-in."
        }
    }
}

/// Mockup S10Login3, screen 8: in My day until "Sign In Again" or "Later".
struct GoogleSignedOutCard: View {
    let signIn: () -> Void
    let later: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Google signed you out")
                .font(.system(size: 15, weight: .semibold))
            Text("Your blocks still work through this iPhone. Sign in again to move meetings and answer invitations here.")
                .font(.system(size: 13))
                .foregroundStyle(Ink.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 20) {
                Button("Sign In Again", action: signIn)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Tone.link)
                Button("Later", action: later)
                    .font(.system(size: 15))
                    .foregroundStyle(Ink.secondary)
            }
            .buttonStyle(.plain)
            .padding(.top, 2)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard(radius: 18)
    }
}

/// A plain round "G". Google's own sign-in mark only with its brand rules,
/// which are not checked yet (mockup S10Login, 2026-11-29).
private struct AccountBadge: View {
    var size: CGFloat = 28
    /// A sage ring: this account is signed in (mockup S10eAccounts).
    var ringed = false
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Text("G")
            .font(.system(size: size * 0.5, weight: .semibold))
            .foregroundStyle(Ink.primary)
            .frame(width: size, height: size)
            .background(Circle().fill(Ink.primary.opacity(0.12)))
            .overlay {
                if ringed { Circle().strokeBorder(HoldsPalette.connected(scheme), lineWidth: 1.5) }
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
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                Text(title)
                    .font(.system(size: 17))
                    .foregroundStyle(.primary)
                if checked { ConnectedCheck(size: 14) }
            }
            Text(detail)
                .font(.system(size: 13))
                .foregroundStyle(detailColor.map { AnyShapeStyle($0) } ?? AnyShapeStyle(.secondary))
                .lineLimit(isAddress ? 1 : nil)
                .truncationMode(.middle)
                .fixedSize(horizontal: false, vertical: !isAddress)
            if let warning {
                Text(warning)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(HoldsPalette.amber)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
