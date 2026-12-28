import Foundation

/// Lightweight Server-Sent Events (SSE) client for `GET /api/events`.
/// Connects only while the iOS app is in the foreground (`.active`) and stops immediately on `.background` / `.inactive`.
@MainActor
final class EventStream {
    private static let backoffSeconds: [UInt64] = [1, 2, 5, 10, 30]
    private static let coalesceNanos: UInt64 = 250_000_000 // 250ms

    private var streamTask: Task<Void, Never>?
    private var coalesceTask: Task<Void, Never>?
    private var pendingDomains: Set<String> = []
    private var hasConnectedOnce = false

    func start(
        onDomains: @escaping @MainActor ([String]) -> Void,
        onReconnect: @escaping @MainActor () -> Void,
        onUnauthorized: @escaping @MainActor () -> Void
    ) {
        guard streamTask == nil else { return }
        streamTask = Task { [weak self] in
            var backoffIdx = 0
            while !Task.isCancelled {
                guard let token = TokenStore.token, !token.isEmpty,
                      let url = URL(string: LinksAPI.baseURL + "/api/events") else {
                    return
                }
                var request = URLRequest(url: url)
                request.httpMethod = "GET"
                request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
                request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
                request.cachePolicy = .reloadIgnoringLocalCacheData
                request.timeoutInterval = 90

                do {
                    let (bytes, response) = try await URLSession.shared.bytes(for: request)
                    guard let http = response as? HTTPURLResponse else {
                        throw URLError(.badServerResponse)
                    }
                    if http.statusCode == 401 {
                        onUnauthorized()
                        self?.streamTask = nil
                        return
                    }
                    guard (200...299).contains(http.statusCode) else {
                        throw URLError(.badServerResponse)
                    }

                    var eventName = "message"
                    var dataLines: [String] = []

                    for try await line in bytes.lines {
                        if Task.isCancelled { break }
                        if line.isEmpty {
                            // Empty line terminates an SSE frame.
                            if eventName == "connected" {
                                let wasReconnect = self?.hasConnectedOnce ?? false
                                self?.hasConnectedOnce = true
                                backoffIdx = 0
                                if wasReconnect { onReconnect() }
                            } else if eventName == "change", !dataLines.isEmpty {
                                let payload = dataLines.joined(separator: "\n")
                                self?.enqueue(payload: payload, onDomains: onDomains)
                            }
                            eventName = "message"
                            dataLines.removeAll(keepingCapacity: true)
                            continue
                        }
                        if line.hasPrefix(":") { continue }
                        if line.hasPrefix("event:") {
                            eventName = line.dropFirst(6).trimmingCharacters(in: .whitespaces)
                        } else if line.hasPrefix("data:") {
                            let val = line.dropFirst(5)
                            dataLines.append(val.hasPrefix(" ") ? String(val.dropFirst()) : String(val))
                        }
                    }
                } catch {
                    if Task.isCancelled { break }
                }

                guard !Task.isCancelled else { break }
                let delay = Self.backoffSeconds[min(backoffIdx, Self.backoffSeconds.count - 1)]
                backoffIdx = min(backoffIdx + 1, Self.backoffSeconds.count - 1)
                try? await Task.sleep(nanoseconds: delay * 1_000_000_000)
            }
            self?.streamTask = nil
        }
    }

    func stop() {
        streamTask?.cancel()
        streamTask = nil
        coalesceTask?.cancel()
        coalesceTask = nil
        pendingDomains.removeAll()
    }

    private func enqueue(payload: String, onDomains: @escaping @MainActor ([String]) -> Void) {
        struct ChangePayload: Decodable {
            let domains: [String]
        }
        guard let data = payload.data(using: .utf8),
              let decoded = try? JSONDecoder().decode(ChangePayload.self, from: data),
              !decoded.domains.isEmpty else { return }
        pendingDomains.formUnion(decoded.domains)
        guard coalesceTask == nil else { return }
        coalesceTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: Self.coalesceNanos)
            guard let self, !Task.isCancelled else { return }
            self.coalesceTask = nil
            let batch = Array(self.pendingDomains)
            self.pendingDomains.removeAll()
            if !batch.isEmpty {
                onDomains(batch)
            }
        }
    }
}
