// On-device CoreML adapter for `MicroduckEmpathy.mlpackage` (empathy-layer.md section 3).
//
// Fenced in `StudioEmpathy` behind `#if canImport(CoreML)` so `StudioKit` stays Linux-testable
// and `StopPath` never imports CoreML. Loads lazily after opening audio/connect so app launch
// never stalls.

#if canImport(CoreML)
import CoreML
import Foundation
import StudioKit

public final class EmpathyCoreMLClassifier: EmpathyClassifier, @unchecked Sendable {
    public let info: EmpathyModelInfo

    public enum Failure: Error, Equatable, Sendable {
        case emptyTokens
        case missingOutput(String)
        case unexpectedOutputCount(expected: Int, got: Int)
    }

    private let modelURL: URL
    private let tokenize: @Sendable (String) -> [Int]
    private let labels: [DuckEmotion]
    private let lock = NSLock()
    private var loadedModel: MLModel?

    public init(
        modelURL: URL,
        info: EmpathyModelInfo,
        labels: [DuckEmotion] = DuckEmotion.allCases,
        tokenize: @escaping @Sendable (String) -> [Int]
    ) {
        self.modelURL = modelURL
        self.info = info
        self.labels = labels
        self.tokenize = tokenize
    }

    private func model() throws -> MLModel {
        lock.lock()
        defer { lock.unlock() }
        if let existing = loadedModel { return existing }
        let config = MLModelConfiguration()
        config.computeUnits = .all
        let compiled = try MLModel(contentsOf: modelURL, configuration: config)
        loadedModel = compiled
        return compiled
    }

    public func score(_ text: String, head: EmpathyHead) async throws -> [DuckEmotion: Double] {
        let rawIds = tokenize(text)
        let ids = EmpathyTokens.truncateLast(rawIds, maxTokens: info.maxTokens)
        guard !ids.isEmpty else { throw Failure.emptyTokens }

        let mlModel = try model()
        let seqLen = NSNumber(value: ids.count)
        let inputIds = try MLMultiArray(shape: [1, seqLen], dataType: .int32)
        let attnMask = try MLMultiArray(shape: [1, seqLen], dataType: .int32)
        for (i, tok) in ids.enumerated() {
            inputIds[i] = NSNumber(value: Int32(tok))
            attnMask[i] = 1
        }

        let provider = try MLDictionaryFeatureProvider(dictionary: [
            "input_ids": MLFeatureValue(multiArray: inputIds),
            "attention_mask": MLFeatureValue(multiArray: attnMask),
        ])
        let out = try await mlModel.prediction(from: provider)
        let outputName = head == .react ? "react_probs" : "say_probs"
        guard let arr = out.featureValue(for: outputName)?.multiArrayValue else {
            throw Failure.missingOutput(outputName)
        }
        guard arr.count == labels.count else {
            throw Failure.unexpectedOutputCount(expected: labels.count, got: arr.count)
        }

        var probs: [DuckEmotion: Double] = [:]
        probs.reserveCapacity(labels.count)
        for (i, label) in labels.enumerated() {
            probs[label] = arr[i].doubleValue
        }
        return probs
    }
}
#endif
