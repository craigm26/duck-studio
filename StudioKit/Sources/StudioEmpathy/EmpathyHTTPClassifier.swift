// Optional LAN HTTP sidecar adapter for `duckbatch/scripts/empathy_server.py`
// (empathy-layer.md section 3).
//
// No hosted default, no cookies, no disk cache, and no logging of transcripts.

import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import StudioKit

public struct EmpathyHTTPResponse: Equatable, Hashable, Sendable, Codable {
    public let emotion: String
    public let probability: Double
    public let sound: String?
    public let preemptedBy: String?
    public let filler: Bool
    public let shouldPlay: Bool
    public let latencyMs: Double
    public let generation: UInt64

    enum CodingKeys: String, CodingKey {
        case emotion
        case probability
        case sound
        case preemptedBy = "preempted_by"
        case filler
        case shouldPlay = "should_play"
        case latencyMs = "latency_ms"
        case generation
    }

    /// Decode a sidecar `/empathy` JSON body into a sparse probability map compatible with
    /// `EmpathyClassifier.score`.
    public func asProbabilities() -> [DuckEmotion: Double] {
        guard let emo = DuckEmotion(rawValue: emotion) else { return [.none: 1.0] }
        if emo == .none {
            return [.none: max(0.0, 1.0 - probability)]
        }
        return [emo: probability, .none: max(0.0, 1.0 - probability)]
    }
}

public final class EmpathyHTTPClassifier: EmpathyClassifier, @unchecked Sendable {
    public let info: EmpathyModelInfo
    public let baseURL: URL
    private let session: URLSession

    public enum Failure: Error, Equatable, Sendable {
        case invalidScheme
        case httpStatus(Int)
        case badResponse
    }

    public init(
        baseURL: URL,
        info: EmpathyModelInfo,
        timeoutSeconds: TimeInterval = 5.0
    ) throws {
        guard let scheme = baseURL.scheme?.lowercased(), scheme == "http" || scheme == "https" else {
            throw Failure.invalidScheme
        }
        self.baseURL = baseURL
        self.info = info
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = timeoutSeconds
        cfg.httpCookieStorage = nil
        cfg.urlCache = nil
        self.session = URLSession(configuration: cfg)
    }

    public func score(_ text: String, head: EmpathyHead) async throws -> [DuckEmotion: Double] {
        var req = URLRequest(url: baseURL.appendingPathComponent("empathy"))
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let payload: [String: Any] = [
            "text": text,
            "kind": head.rawValue,
            "expressiveness": EmpathyExpressiveness.evenWhenUnsure.rawValue,
        ]
        req.httpBody = try JSONSerialization.data(withJSONObject: payload)

        let (data, response) = try await session.data(for: req)
        guard let http = response as? HTTPURLResponse else { throw Failure.badResponse }
        guard http.statusCode == 200 else { throw Failure.httpStatus(http.statusCode) }
        let decoded = try JSONDecoder().decode(EmpathyHTTPResponse.self, from: data)
        return decoded.asProbabilities()
    }

    public func cancelRemote() async throws {
        var req = URLRequest(url: baseURL.appendingPathComponent("cancel"))
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = Data("{}".utf8)
        let (_, response) = try await session.data(for: req)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            throw Failure.badResponse
        }
    }
}
