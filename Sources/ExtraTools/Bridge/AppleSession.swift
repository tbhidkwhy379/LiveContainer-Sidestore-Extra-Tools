//
//  AppleSession.swift
//  Extra Tools — part of Unified Sideload Host
//
//  Copyright (C) 2026 the Unified Sideload Host contributors.
//  Licensed under the GNU Affero General Public License v3.0. See LICENSE.
//
//  Apple ID sign-in on this iPhone. The password goes to the bridge once, for
//  Apple's sign-in, and is not saved. The session lives in memory only.
//

import SwiftUI

@MainActor
final class AppleSession: ObservableObject {
    /// This iPhone's owner. The signing key stays between launches.
    static let mine = AppleSession(slot: "mine")
    /// The other person in Side by Side. Everything is deleted afterwards.
    static let theirs = AppleSession(slot: "theirs")

    nonisolated static let anisetteKey = "ExtraToolsAnisetteURL"
    nonisolated static let defaultAnisetteURL = "https://ani.iloader.app"
    static var anisetteURL: String {
        let stored = UserDefaults.standard.string(forKey: anisetteKey) ?? ""
        return stored.isEmpty ? defaultAnisetteURL : stored
    }

    let slot: String
    @Published private(set) var email: String?
    @Published private(set) var isBusy = false
    @Published var error: String?

    private init(slot: String) { self.slot = slot }

    var storageDirectory: URL {
        let base = slot == "mine"
            ? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            : FileManager.default.temporaryDirectory
        return base.appendingPathComponent("ExtraTools/signing-\(slot)", isDirectory: true)
    }

    func signIn(email: String, password: String) async {
        isBusy = true
        error = nil
        defer { isBusy = false }
        do {
            _ = try await Bridge.run([
                "op": "signin",
                "slot": slot,
                "email": email,
                "password": password,
                "anisette_url": Self.anisetteURL,
                "storage_dir": storageDirectory.path,
            ])
            self.email = email
        } catch {
            self.error = error.localizedDescription
        }
    }

    func signOut() async {
        _ = try? await Bridge.run(["op": "signout", "slot": slot])
        email = nil
        if slot != "mine" {
            try? FileManager.default.removeItem(at: storageDirectory)
        }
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
                    Button("Sign out") { Task { await session.signOut() } }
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

                if let error = session.error {
                    Text(error).font(.caption).foregroundStyle(ExtraToolsTheme.warning)
                }

                Text(Bridge.isAvailable
                     ? "The password is used on this iPhone to sign in to Apple and is not saved. The anisette server gets device identifiers, never your Apple ID or password."
                     : "This build does not contain the signing bridge.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
