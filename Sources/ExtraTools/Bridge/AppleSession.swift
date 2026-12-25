//
//  AppleSession.swift
//  Extra Tools — part of Unified Sideload Host
//
//  Copyright (C) 2026 the Unified Sideload Host contributors.
//  Licensed under the GNU Affero General Public License v3.0. See LICENSE.
//
//  Apple ID sign-in on this iPhone. The password goes to the bridge once, for
//  Apple's SRP sign-in, and is never saved. For "mine", only the developer
//  session token is saved in the Keychain and restored on later launches.
//  The Side by Side ("theirs") session stays in memory and is deleted on Done.
//

import SwiftUI

@MainActor
final class AppleSession: ObservableObject {
    /// This iPhone's owner. The signing key and token persist between launches.
    static let mine = AppleSession(slot: "mine")
    /// The other person in Side by Side. Everything is deleted afterwards.
    static let theirs = AppleSession(slot: "theirs")

    nonisolated static let anisetteKey = "ExtraToolsAnisetteURL"
    // macOS-library server first in the MIT BariStore anisette order.
    nonisolated static let defaultAnisetteURL = "https://new.ani.sidestore.io"
    static var anisetteURL: String {
        let stored = UserDefaults.standard.string(forKey: anisetteKey) ?? ""
        return stored.isEmpty ? defaultAnisetteURL : stored
    }

    let slot: String
    @Published private(set) var email: String?
    @Published private(set) var teamID: String?
    @Published private(set) var teamName: String?
    @Published private(set) var isFreeTeam = false
    @Published private(set) var savedEmail: String?
    @Published private(set) var isBusy = false
    @Published private(set) var isRestoring = false
    @Published var error: String?

    private var didAttemptRestore = false

    private init(slot: String) {
        self.slot = slot
        if slot == "mine" {
            savedEmail = AppleSessionKeychain.load()?.email
        }
    }

    var storageDirectory: URL {
        let base = slot == "mine"
            ? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            : FileManager.default.temporaryDirectory
        return base.appendingPathComponent("ExtraTools/signing-\(slot)", isDirectory: true)
    }

    var hasActiveSession: Bool { email != nil && !isRestoring }

    var accountBadge: String {
        guard email != nil else { return "Not signed in" }
        return isFreeTeam ? "Free Apple ID" : "Paid developer team"
    }

    /// True only when Apple itself turned the saved login down. Everything else
    /// keeps it: offline, DNS, timeouts, HTTP 5xx, and anisette trouble
    /// (-29004, -2, -45061), which says nothing about the login.
    nonisolated static func isCredentialRejection(_ message: String) -> Bool {
        let rejections = [
            "Developer error 1100:", // "Your session has expired"
            "Auth error -20101", "Auth error -20970", "Auth error -22406",
        ]
        if rejections.contains(where: { message.contains($0) }) { return true }
        return message.contains("Developer request failed") && message.contains("401 Unauthorized")
    }

    /// Restores the saved "mine" token from the Keychain. A success or a refusal
    /// is final for this launch; any other failure can be retried.
    func restoreIfNeeded() async {
        guard slot == "mine", !didAttemptRestore, email == nil else { return }
        didAttemptRestore = true
        guard Bridge.isAvailable else {
            // Do not leave the card on the "Restoring…" spinner forever.
            savedEmail = nil
            error = "This build does not contain ExtraToolsBridge.dylib, so the saved Apple account cannot be restored."
            return
        }
        guard let saved = AppleSessionKeychain.load() else { return }

        isRestoring = true
        error = nil
        defer { isRestoring = false }
        do {
            let result = try await Bridge.run([
                "op": "restore_session",
                "slot": slot,
                "email": saved.email,
                "adsid": saved.adsid,
                "token": saved.token,
                "duration": saved.duration,
                "expiry": saved.expiry,
                "anisette_url": Self.anisetteURL,
                "storage_dir": storageDirectory.path,
            ])
            let info = result as? [String: Any] ?? [:]
            apply(
                email: saved.email,
                teamID: info["team_id"] as? String ?? saved.teamID,
                teamName: info["team_name"] as? String ?? saved.teamName,
                isFree: info["is_free"] as? Bool ?? saved.isFree
            )
            let refreshed = SavedAppleSession(
                email: saved.email,
                teamID: teamID ?? saved.teamID,
                teamName: teamName ?? saved.teamName,
                isFree: isFreeTeam,
                adsid: saved.adsid,
                token: saved.token,
                duration: saved.duration,
                expiry: saved.expiry
            )
            try? AppleSessionKeychain.save(refreshed)
            savedEmail = saved.email
            error = nil
        } catch {
            guard Self.isCredentialRejection(error.localizedDescription) else {
                didAttemptRestore = false
                self.error = "Could not reach Apple, so your saved login was kept. \(error.localizedDescription)"
                return
            }
            // An expired or refused token must not block a fresh sign-in.
            AppleSessionKeychain.delete()
            savedEmail = nil
            email = nil
            teamID = nil
            teamName = nil
            isFreeTeam = false
            self.error = "Apple no longer accepts the saved session. Sign in again. \(error.localizedDescription)"
        }
    }

    func signIn(email: String, password: String) async {
        isBusy = true
        error = nil
        defer { isBusy = false }
        do {
            let result = try await Bridge.run([
                "op": "signin",
                "slot": slot,
                "email": email,
                "password": password,
                "anisette_url": Self.anisetteURL,
                "storage_dir": storageDirectory.path,
            ])
            let info = result as? [String: Any] ?? [:]
            let teamID = info["team_id"] as? String
            let teamName = info["team_name"] as? String ?? ""
            let isFree = info["is_free"] as? Bool ?? false
            apply(email: email, teamID: teamID, teamName: teamName, isFree: isFree)

            if slot == "mine" {
                let token = info["session"] as? [String: Any] ?? [:]
                if let adsid = token["adsid"] as? String,
                   let value = token["token"] as? String,
                   let teamID {
                    let saved = SavedAppleSession(
                        email: email,
                        teamID: teamID,
                        teamName: teamName,
                        isFree: isFree,
                        adsid: adsid,
                        token: value,
                        duration: (token["duration"] as? NSNumber)?.uint64Value ?? 0,
                        expiry: (token["expiry"] as? NSNumber)?.uint64Value ?? 0
                    )
                    try AppleSessionKeychain.save(saved)
                    savedEmail = email
                } else {
                    throw BridgeError(message: "Apple sign-in returned no session token to save.")
                }
            }
        } catch {
            self.error = error.localizedDescription
        }
    }

    /// Sign out clears the bridge session and the saved Keychain token.
    /// `forget` also removes the signing key and anisette state.
    func signOut(forget: Bool = false) async {
        isBusy = true
        defer { isBusy = false }
        _ = try? await Bridge.run(["op": "signout", "slot": slot])
        if slot == "mine" {
            AppleSessionKeychain.delete()
            savedEmail = nil
        }
        if slot != "mine" || forget {
            try? FileManager.default.removeItem(at: storageDirectory)
        }
        email = nil
        teamID = nil
        teamName = nil
        isFreeTeam = false
        error = nil
    }

    func switchAccount() async {
        await signOut(forget: false)
    }

    func forgetAccount() async {
        await signOut(forget: true)
    }

    /// Clears the saved anisette identity and route for this slot, so the next
    /// sign-in provisions a fresh identity. It keeps the Apple ID and keychain
    /// token; use Sign Out or Forget Account to remove those.
    func resetAnisetteState() async -> String {
        isBusy = true
        defer { isBusy = false }
        do {
            _ = try await Bridge.run([
                "op": "reset_anisette",
                "slot": slot,
                "storage_dir": storageDirectory.path,
            ])
            return "Anisette state cleared. Sign in again if Apple still refuses the sign-in."
        } catch {
            return "Could not reset the anisette state: \(error.localizedDescription)"
        }
    }

    private func apply(email: String, teamID: String?, teamName: String, isFree: Bool) {
        self.email = email
        self.teamID = teamID
        self.teamName = teamName
        self.isFreeTeam = isFree
    }
}

struct AppleSignInCard: View {
    @ObservedObject var session: AppleSession
    let title: String

    @State private var email = ""
    @State private var password = ""

    var body: some View {
        ExtraToolsCard {
            VStack(alignment: .leading, spacing: 12) {
                Text(title).font(ExtraToolsTheme.titleFont())

                if let signedIn = session.email {
                    ExtraToolsValueRow(title: "Signed in", value: signedIn, valueColor: ExtraToolsTheme.success)
                    if let teamName = session.teamName, !teamName.isEmpty {
                        ExtraToolsValueRow(title: "Team", value: teamName)
                    }
                    ExtraToolsValueRow(
                        title: "Account type",
                        value: session.accountBadge,
                        valueColor: session.isFreeTeam ? .orange : ExtraToolsTheme.success
                    )
                    HStack(spacing: 14) {
                        Button("Sign Out") { Task { await session.signOut() } }
                        Button("Forget Account", role: .destructive) { Task { await session.forgetAccount() } }
                        Button("Switch Account") { Task { await session.switchAccount() } }
                    }
                    .font(.subheadline)
                    .disabled(session.isBusy)
                } else if let saved = session.savedEmail {
                    ExtraToolsValueRow(title: "Saved Apple ID", value: saved, valueColor: .orange)
                    if session.isRestoring {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text("Restoring the saved Keychain session…")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    } else {
                        if let error = session.error {
                            Text(error).font(.caption).foregroundStyle(ExtraToolsTheme.warning)
                        }
                        Button("Retry") { Task { await session.restoreIfNeeded() } }
                            .font(.subheadline)
                    }
                    Button("Sign In With Another Account") { Task { await session.switchAccount() } }
                        .font(.subheadline)
                } else {
                    TextField("Apple ID email", text: $email)
                        .textContentType(.username)
                        .keyboardType(.emailAddress)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .textFieldStyle(.roundedBorder)
                    SecureField("Password", text: $password)
                        .textContentType(.password)
                        .textFieldStyle(.roundedBorder)

                    ExtraToolsPrimaryButton(
                        title: session.isBusy ? "Signing in…" : "Sign in",
                        systemImage: "person.crop.circle",
                        tint: .blue,
                        isEnabled: Bridge.isAvailable && !session.isBusy && !email.isEmpty && !password.isEmpty
                    ) {
                        let secret = password
                        password = ""
                        Task { await session.signIn(email: email, password: secret) }
                    }
                }

                if let error = session.error, session.email == nil, session.savedEmail == nil {
                    Text(error).font(.caption).foregroundStyle(ExtraToolsTheme.warning)
                }

                Text(session.slot == "mine"
                     ? "The password is used only for Apple's sign-in and is never saved. The session token is stored encrypted in the iOS Keychain (this device only) and restored at launch. Sign Out or Forget Account removes it."
                     : "The password is used only for Apple's sign-in and is never saved. This account is temporary and is forgotten when you tap Done.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
