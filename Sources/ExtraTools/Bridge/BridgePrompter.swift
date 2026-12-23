//
//  BridgePrompter.swift
//  Extra Tools — part of Unified Sideload Host
//
//  Copyright (C) 2026 the Unified Sideload Host contributors.
//  Licensed under the GNU Affero General Public License v3.0. See LICENSE.
//
//  Questions the bridge asks mid-operation: two-factor codes, and which
//  certificate to revoke. The bridge thread waits for the answer.
//

import SwiftUI

struct BridgeChoice: Identifiable {
    let id: String
    let label: String
}

struct BridgePrompt: Identifiable {
    enum Kind {
        case code(error: String?, phones: [BridgeChoice])
        case certificates([BridgeChoice])
    }

    let id = UUID()
    let kind: Kind
}

final class BridgePrompter: ObservableObject, @unchecked Sendable {
    static let shared = BridgePrompter()

    /// Main thread only.
    @Published var prompt: BridgePrompt?
    private var reply: ((String) -> Void)?

    private final class Box: @unchecked Sendable {
        var value = ""
    }

    /// Called on the bridge thread.
    func handle(_ event: [String: Any]) -> String {
        let kind: BridgePrompt.Kind
        switch event["event"] as? String {
        case "2fa":
            let phones = (event["numbers"] as? [[String: Any]] ?? []).compactMap { entry -> BridgeChoice? in
                guard let id = entry["id"] as? Int else { return nil }
                return BridgeChoice(id: String(id), label: entry["label"] as? String ?? "Phone")
            }
            kind = .code(error: event["error"] as? String, phones: phones)
        case "certificates":
            kind = .certificates((event["certificates"] as? [[String: Any]] ?? []).compactMap { entry in
                guard let serial = entry["serial"] as? String else { return nil }
                return BridgeChoice(id: serial, label: entry["name"] as? String ?? serial)
            })
        default:
            return ""
        }

        let box = Box()
        let done = DispatchSemaphore(value: 0)
        DispatchQueue.main.async {
            self.reply = { answer in
                box.value = answer
                done.signal()
            }
            self.prompt = BridgePrompt(kind: kind)
        }
        done.wait()
        return box.value
    }

    /// Main thread. An empty answer cancels.
    func answer(_ value: String) {
        let send = reply
        reply = nil
        prompt = nil
        send?(value)
    }
}

struct BridgePromptSheet: View {
    let prompt: BridgePrompt
    @State private var code = ""

    var body: some View {
        NavigationStack {
            Form {
                switch prompt.kind {
                case let .code(error, phones):
                    Section {
                        TextField("Verification code", text: $code)
                            .keyboardType(.numberPad)
                            .textContentType(.oneTimeCode)
                        Button("Submit") { BridgePrompter.shared.answer("code:\(code)") }
                            .disabled(code.isEmpty)
                    } footer: {
                        Text(error ?? "Enter the code Apple sent to the account's trusted device.")
                    }
                    Section("Send a text instead") {
                        ForEach(phones) { phone in
                            Button(phone.label) { BridgePrompter.shared.answer("sms:\(phone.id)") }
                        }
                    }
                case let .certificates(certificates):
                    Section {
                        ForEach(certificates) { certificate in
                            Button("Revoke \(certificate.label)", role: .destructive) {
                                BridgePrompter.shared.answer(certificate.id)
                            }
                        }
                    } footer: {
                        Text("This account is at its certificate limit. Apps signed with a revoked certificate stop opening until they are signed again.")
                    }
                }
            }
            .navigationTitle("Apple Account")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { BridgePrompter.shared.answer("") }
                }
            }
        }
        .interactiveDismissDisabled()
        .presentationDetents([.medium, .large])
    }
}
