//
//  IPAInstaller.swift
//  Extra Tools — part of Unified Sideload Host
//
//  Copyright (C) 2026 the Unified Sideload Host contributors.
//  Licensed under the GNU Affero General Public License v3.0. See LICENSE.
//
//  Sends a picked `.ipa` to a nearby device. The receiver listens with the same
//  Bonjour service and takes a plain HTTP POST to `/install` with the `.ipa`
//  bytes as the body. Progress comes from URLSession, so the UI shows real bytes.
//

import Foundation
import UniformTypeIdentifiers

extension UTType {
    /// `public.ipa` is not in the system list, so ask for the extension.
    static var ipaArchive: UTType {
        UTType(filenameExtension: "ipa") ?? .data
    }
}

@MainActor
final class IPAInstaller: NSObject, ObservableObject {
    enum State: Equatable {
        case idle
        case sending
        case finished
        case failed(String)

        var isSending: Bool { self == .sending }
    }

    @Published private(set) var state: State = .idle
    @Published private(set) var progress: Double = 0
    @Published private(set) var sentBytes: Int64 = 0
    @Published private(set) var totalBytes: Int64 = 0
    @Published private(set) var fileName: String = ""

    private var session: URLSession?
    private var task: URLSessionUploadTask?

    /// Copies the picked file into the app container, so the security-scoped
    /// URL can be released before the upload starts.
    static func stage(_ url: URL) throws -> URL {
        let needsScope = url.startAccessingSecurityScopedResource()
        defer {
            if needsScope { url.stopAccessingSecurityScopedResource() }
        }

        let destination = FileManager.default.temporaryDirectory
            .appendingPathComponent("Incoming-\(UUID().uuidString).ipa")
        try FileManager.default.copyItem(at: url, to: destination)
        return destination
    }

    func install(stagedFile: URL, to peer: NearbyPeer) {
        cancel()
        fileName = stagedFile.lastPathComponent
        progress = 0
        sentBytes = 0
        if let attributes = try? FileManager.default.attributesOfItem(atPath: stagedFile.path),
           let size = attributes[.size] as? NSNumber {
            totalBytes = size.int64Value
        } else {
            totalBytes = 0
        }

        guard let url = URL(string: "http://\(peer.host):\(peer.port)/install") else {
            state = .failed("The address of \(peer.name) is not valid.")
            return
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
        request.setValue(stagedFile.lastPathComponent, forHTTPHeaderField: "X-IPA-Name")
        request.timeoutInterval = 120

        let session = URLSession(configuration: .default, delegate: self, delegateQueue: nil)
        self.session = session

        let task = session.uploadTask(with: request, fromFile: stagedFile)
        self.task = task
        state = .sending
        task.resume()
    }

    func cancel() {
        task?.cancel()
        task = nil
        session?.invalidateAndCancel()
        session = nil
        if state.isSending { state = .idle }
    }
}

extension IPAInstaller: URLSessionTaskDelegate {
    nonisolated func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        didSendBodyData bytesSent: Int64,
        totalBytesSent: Int64,
        totalBytesExpectedToSend: Int64
    ) {
        Task { @MainActor [weak self] in
            // Ignore late callbacks from a cancelled or replaced transfer.
            guard let self, self.task === task else { return }
            self.sentBytes = totalBytesSent
            if totalBytesExpectedToSend > 0 {
                self.totalBytes = totalBytesExpectedToSend
                self.progress = min(1, Double(totalBytesSent) / Double(totalBytesExpectedToSend))
            }
        }
    }

    nonisolated func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        didCompleteWithError error: Error?
    ) {
        let status = (task.response as? HTTPURLResponse)?.statusCode
        let message = error?.localizedDescription

        Task { @MainActor [weak self] in
            // A cancelled task still completes. It must not overwrite the idle
            // state or tear down the transfer that replaced it.
            guard let self, self.task === task else { return }
            self.session?.finishTasksAndInvalidate()
            self.session = nil
            self.task = nil

            if let message {
                self.state = .failed("The transfer stopped. \(message)")
                return
            }
            if let status, (200..<300).contains(status) {
                self.progress = 1
                self.state = .finished
            } else {
                let code = status.map(String.init) ?? "no answer"
                self.state = .failed("The nearby device answered with \(code).")
            }
        }
    }
}
