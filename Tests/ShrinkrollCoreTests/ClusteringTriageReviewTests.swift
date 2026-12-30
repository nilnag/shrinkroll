import XCTest
@testable import ShrinkrollCore

final class ClusteringTriageReviewTests: XCTestCase {
    // MARK: - SimilarityClusterer

    func testCosineDistanceBasicAndEdgeCases() {
        let identical = SimilarityClusterer.cosineDistance([1, 2, 3], [1, 2, 3])
        XCTAssertNotNil(identical)
        XCTAssertEqual(identical ?? -1, 0, accuracy: 1e-6)

        let scaled = SimilarityClusterer.cosineDistance([1, 2, 3], [10, 20, 30])
        XCTAssertNotNil(scaled)
        XCTAssertEqual(scaled ?? -1, 0, accuracy: 1e-6)

        let orthogonal = SimilarityClusterer.cosineDistance([1, 0], [0, 1])
        XCTAssertNotNil(orthogonal)
        XCTAssertEqual(orthogonal ?? -1, 1, accuracy: 1e-6)

        let opposite = SimilarityClusterer.cosineDistance([1, 0], [-1, 0])
        XCTAssertNotNil(opposite)
        XCTAssertEqual(opposite ?? -1, 2, accuracy: 1e-6)

        XCTAssertNil(SimilarityClusterer.cosineDistance([], []))
        XCTAssertNil(SimilarityClusterer.cosineDistance([1, 2], [1, 2, 3]))
        XCTAssertNil(SimilarityClusterer.cosineDistance([0, 0], [1, 0]))
        XCTAssertNil(SimilarityClusterer.cosineDistance([1, 0], [0, 0]))
    }

    func testL2DistanceBasicAndEdgeCases() {
        XCTAssertEqual(SimilarityClusterer.l2Distance([1, 2, 3], [1, 2, 3]), 0)
        let tri = SimilarityClusterer.l2Distance([0, 0], [3, 4])
        XCTAssertNotNil(tri)
        XCTAssertEqual(tri ?? -1, 5, accuracy: 1e-6)

        XCTAssertNil(SimilarityClusterer.l2Distance([], []))
        XCTAssertNil(SimilarityClusterer.l2Distance([1, 2], [1]))
    }

    func testClusterEmptyAndSingletons() {
        XCTAssertEqual(SimilarityClusterer.cluster([]), [])

        let solo = FeaturePrintCandidate(
            id: "a",
            vector: [1, 0],
            sharpnessScore: 0.9,
            pixelWidth: 4000,
            pixelHeight: 3000,
            fileBytes: 5_000_000
        )
        XCTAssertEqual(SimilarityClusterer.cluster([solo], includeSingletons: false), [])

        let withSingletons = SimilarityClusterer.cluster([solo], includeSingletons: true)
        XCTAssertEqual(withSingletons.count, 1)
        XCTAssertEqual(withSingletons[0].id, "a")
        XCTAssertEqual(withSingletons[0].keeperID, "a")
        XCTAssertEqual(withSingletons[0].duplicateIDs, [])
        XCTAssertEqual(withSingletons[0].members, [solo])
    }

    func testClusterExactNearAndMismatchedVectors() {
        let a = FeaturePrintCandidate(id: "a", vector: [1, 0, 0], sharpnessScore: 0.6, pixelWidth: 1000, pixelHeight: 1000, fileBytes: 1_000_000)
        let b = FeaturePrintCandidate(id: "b", vector: [1, 0, 0], sharpnessScore: 0.9, pixelWidth: 1000, pixelHeight: 1000, fileBytes: 1_000_000)
        let c = FeaturePrintCandidate(id: "c", vector: [0.98, 0.2, 0], sharpnessScore: 0.7, pixelWidth: 1000, pixelHeight: 1000, fileBytes: 1_000_000)
        let d = FeaturePrintCandidate(id: "d", vector: [0, 1, 0], sharpnessScore: 0.99, pixelWidth: 1000, pixelHeight: 1000, fileBytes: 1_000_000)
        let badLen = FeaturePrintCandidate(id: "e", vector: [1, 0], sharpnessScore: 1.0, pixelWidth: 5000, pixelHeight: 5000, fileBytes: 9_000_000)
        let empty = FeaturePrintCandidate(id: "f", vector: [], sharpnessScore: 1.0, pixelWidth: 5000, pixelHeight: 5000, fileBytes: 9_000_000)

        let clusters = SimilarityClusterer.cluster(
            [empty, c, d, badLen, a, b],
            metric: .cosineDistance,
            threshold: 0.08,
            includeSingletons: false
        )

        XCTAssertEqual(clusters.count, 1)
        XCTAssertEqual(clusters[0].keeperID, "b")
        XCTAssertEqual(clusters[0].duplicateIDs, ["c", "a"])
        XCTAssertEqual(clusters[0].members.map(\.id), ["b", "c", "a"])
    }

    func testClusterL2MetricPreventsChainedFalseDuplicates() {
        let a = FeaturePrintCandidate(id: "a", vector: [0, 0], sharpnessScore: 0.5, pixelWidth: 100, pixelHeight: 100, fileBytes: 100)
        let b = FeaturePrintCandidate(id: "b", vector: [0.4, 0], sharpnessScore: 0.5, pixelWidth: 100, pixelHeight: 100, fileBytes: 100)
        let c = FeaturePrintCandidate(id: "c", vector: [0.8, 0], sharpnessScore: 0.8, pixelWidth: 100, pixelHeight: 100, fileBytes: 100)

        // Star-from-keeper: dist(c, b) = 0.4 <= 0.5 (duplicate), dist(c, a) = 0.8 > 0.5 (must NOT chain into c!).
        let clusters = SimilarityClusterer.cluster([c, a, b], metric: .l2Distance, threshold: 0.5)
        XCTAssertEqual(clusters.count, 1)
        XCTAssertEqual(clusters[0].keeperID, "c")
        XCTAssertEqual(clusters[0].duplicateIDs, ["b"])

        // 10-vector pan chain must never collapse p9 into p0.
        var pan: [FeaturePrintCandidate] = []
        for i in 0..<10 {
            let angle = Double(i) * 0.35
            pan.append(FeaturePrintCandidate(
                id: "p\(i)",
                vector: [Float(cos(angle)), Float(sin(angle))],
                sharpnessScore: i == 0 ? 1.0 : 0.5,
                pixelWidth: 100,
                pixelHeight: 100,
                fileBytes: 100
            ))
        }
        let panClusters = SimilarityClusterer.cluster(pan, metric: .cosineDistance, threshold: 0.08)
        for cluster in panClusters {
            let keeper = pan.first { $0.id == cluster.keeperID }!
            for dupID in cluster.duplicateIDs {
                let dup = pan.first { $0.id == dupID }!
                let dist = SimilarityClusterer.cosineDistance(keeper.vector, dup.vector)!
                XCTAssertLessThanOrEqual(dist, 0.08 + 1e-6)
            }
        }
    }

    func testClusterDeduplicatesRepeatedIDsAndClampsPixelAreaOverflow() {
        let lower = FeaturePrintCandidate(id: "a", vector: [1, 0], sharpnessScore: 0.4, pixelWidth: 10, pixelHeight: 10, fileBytes: 10)
        let higher = FeaturePrintCandidate(id: "a", vector: [1, 0], sharpnessScore: 0.9, pixelWidth: 10, pixelHeight: 10, fileBytes: 10)
        let clusters = SimilarityClusterer.cluster([lower, higher], threshold: 0.08, includeSingletons: true)
        XCTAssertEqual(clusters.count, 1)
        XCTAssertEqual(clusters[0].keeperID, "a")
        XCTAssertEqual(clusters[0].duplicateIDs, [])
        XCTAssertEqual(clusters[0].members.first?.sharpnessScore, 0.9)

        let huge = FeaturePrintCandidate(id: "h", vector: [1, 0], sharpnessScore: 0.5, pixelWidth: Int.max, pixelHeight: Int.max, fileBytes: 1)
        XCTAssertEqual(huge.pixelArea, Int64.max)
    }

    func testKeeperSelectionPriorityAndDeterminism() {
        let sharpWinner = FeaturePrintCandidate(id: "z-sharp", vector: [1, 0], sharpnessScore: 0.95, pixelWidth: 100, pixelHeight: 100, fileBytes: 100)
        let areaWinner = FeaturePrintCandidate(id: "y-area", vector: [1, 0], sharpnessScore: 0.80, pixelWidth: 200, pixelHeight: 200, fileBytes: 100)
        let bytesWinner = FeaturePrintCandidate(id: "x-bytes", vector: [1, 0], sharpnessScore: 0.80, pixelWidth: 100, pixelHeight: 100, fileBytes: 500)
        let idWinnerA = FeaturePrintCandidate(id: "a-tie", vector: [1, 0], sharpnessScore: 0.80, pixelWidth: 100, pixelHeight: 100, fileBytes: 100)
        let idLoserB = FeaturePrintCandidate(id: "b-tie", vector: [1, 0], sharpnessScore: 0.80, pixelWidth: 100, pixelHeight: 100, fileBytes: 100)

        let forward = SimilarityClusterer.cluster([sharpWinner, areaWinner, bytesWinner, idWinnerA, idLoserB], threshold: 0.01)
        let reverse = SimilarityClusterer.cluster([idLoserB, idWinnerA, bytesWinner, areaWinner, sharpWinner], threshold: 0.01)

        XCTAssertEqual(forward, reverse)
        XCTAssertEqual(forward.count, 1)
        XCTAssertEqual(forward[0].keeperID, "z-sharp")
        XCTAssertEqual(forward[0].duplicateIDs, ["y-area", "x-bytes", "a-tie", "b-tie"])
    }

    func testPixelAreaClampsNegativeDimensionsAndHandlesNaNSharpness() {
        let negative = FeaturePrintCandidate(id: "neg", vector: [1, 0], sharpnessScore: .nan, pixelWidth: -10, pixelHeight: 200, fileBytes: 50)
        let valid = FeaturePrintCandidate(id: "val", vector: [1, 0], sharpnessScore: 0.1, pixelWidth: 10, pixelHeight: 20, fileBytes: 50)

        XCTAssertEqual(negative.pixelArea, 0)
        XCTAssertEqual(valid.pixelArea, 200)

        let clusters = SimilarityClusterer.cluster([negative, valid], threshold: 0.01)
        XCTAssertEqual(clusters.count, 1)
        XCTAssertEqual(clusters[0].keeperID, "val")
        XCTAssertEqual(clusters[0].duplicateIDs, ["neg"])
    }

    func testClusterOutputOrderIsDeterministicAcrossMultipleClusters() {
        let c1a = FeaturePrintCandidate(id: "m1", vector: [1, 0], sharpnessScore: 0.9, pixelWidth: 10, pixelHeight: 10, fileBytes: 10)
        let c1b = FeaturePrintCandidate(id: "m2", vector: [1, 0], sharpnessScore: 0.5, pixelWidth: 10, pixelHeight: 10, fileBytes: 10)
        let c2a = FeaturePrintCandidate(id: "a1", vector: [0, 1], sharpnessScore: 0.9, pixelWidth: 10, pixelHeight: 10, fileBytes: 10)
        let c2b = FeaturePrintCandidate(id: "a2", vector: [0, 1], sharpnessScore: 0.5, pixelWidth: 10, pixelHeight: 10, fileBytes: 10)

        let r1 = SimilarityClusterer.cluster([c1b, c2b, c1a, c2a], threshold: 0.05)
        let r2 = SimilarityClusterer.cluster([c2a, c1a, c2b, c1b], threshold: 0.05)

        XCTAssertEqual(r1, r2)
        XCTAssertEqual(r1.map(\.keeperID), ["a1", "m1"])
    }

    // MARK: - SwipeTriageModel

    func testSwipeTriageMonthsOrderingAndFiltering() {
        let items = [
            TriageItem(id: "1", monthKey: "2026-09", byteSize: 1_000, isScreenshot: false),
            TriageItem(id: "2", monthKey: "2026-11", byteSize: 2_000, isScreenshot: true),
            TriageItem(id: "3", monthKey: "2026-10", byteSize: 3_000, isScreenshot: false),
            TriageItem(id: "4", monthKey: "2026-11", byteSize: 4_000, isScreenshot: false),
        ]
        let model = SwipeTriageModel(items: items)

        XCTAssertEqual(model.months, ["2026-11", "2026-10", "2026-09"])
        XCTAssertEqual(model.currentItem(inMonth: nil)?.id, "1")
        XCTAssertEqual(model.remainingCount(inMonth: nil), 4)
        XCTAssertEqual(model.currentItem(inMonth: "2026-11")?.id, "2")
        XCTAssertEqual(model.remainingCount(inMonth: "2026-11"), 2)
    }

    func testSwipeTriagePerformActionsAndUndoStack() {
        let items = [
            TriageItem(id: "p1", monthKey: "2026-11", byteSize: 500_000, isScreenshot: true),
            TriageItem(id: "p2", monthKey: "2026-11", byteSize: 800_000, isScreenshot: false),
            TriageItem(id: "p3", monthKey: "2026-10", byteSize: 900_000, isScreenshot: false),
        ]
        var model = SwipeTriageModel(items: items)

        XCTAssertEqual(model.perform(.undo), "Nothing to undo.")

        let queueMsg = model.perform(.queueForRecentlyDeleted, inMonth: "2026-11")
        XCTAssertEqual(queueMsg, "Queued for Recently Deleted. 1 left.")
        XCTAssertEqual(model.queuedAssetIDs, ["p1"])
        XCTAssertEqual(model.keptAssetIDs, [])
        XCTAssertEqual(model.currentItem(inMonth: "2026-11")?.id, "p2")

        let keepMsg = model.perform(.keep, for: "p2", inMonth: "2026-11")
        XCTAssertEqual(keepMsg, "Kept photo. 0 left.")
        XCTAssertEqual(model.keptAssetIDs, ["p2"])
        XCTAssertNil(model.currentItem(inMonth: "2026-11"))
        XCTAssertEqual(model.currentItem(inMonth: nil)?.id, "p3")

        // Overwrite explicit decision and verify undo restores the prior decision.
        _ = model.perform(.queueForRecentlyDeleted, for: "p2", inMonth: "2026-11")
        XCTAssertEqual(model.queuedAssetIDs, ["p1", "p2"])
        XCTAssertEqual(model.keptAssetIDs, [])

        XCTAssertEqual(model.perform(.undo), "Undid last action.")
        XCTAssertEqual(model.queuedAssetIDs, ["p1"])
        XCTAssertEqual(model.keptAssetIDs, ["p2"])

        XCTAssertEqual(model.perform(.undo), "Undid last action.")
        XCTAssertEqual(model.keptAssetIDs, [])
        XCTAssertEqual(model.remainingCount(inMonth: "2026-11"), 1)

        XCTAssertEqual(model.perform(.undo), "Undid last action.")
        XCTAssertEqual(model.queuedAssetIDs, [])
        XCTAssertEqual(model.remainingCount(inMonth: "2026-11"), 2)
        XCTAssertEqual(model.perform(.undo), "Nothing to undo.")
    }

    func testSwipeTriageDeduplicatesIDsHonorsMonthAndScopesUndo() {
        var model = SwipeTriageModel(items: [
            TriageItem(id: "a", monthKey: "2026-11", byteSize: 100, isScreenshot: false),
            TriageItem(id: "a", monthKey: "2026-11", byteSize: 200, isScreenshot: true),
            TriageItem(id: "b", monthKey: "2026-10", byteSize: 300, isScreenshot: false),
        ])
        XCTAssertEqual(model.remainingCount(inMonth: nil), 2)
        XCTAssertEqual(model.remainingCount(inMonth: "2026-11"), 1)

        // Explicit target outside supplied month must NOT mutate.
        XCTAssertEqual(model.perform(.keep, for: "b", inMonth: "2026-11"), "Item is not in selected month.")
        XCTAssertNil(model.decisions["b"])

        _ = model.perform(.keep, for: "a", inMonth: "2026-11")
        _ = model.perform(.queueForRecentlyDeleted, for: "b", inMonth: "2026-10")

        // Month-scoped undo touches ONLY 2026-11, leaving 2026-10 intact!
        XCTAssertEqual(model.perform(.undo, inMonth: "2026-11"), "Undid last action.")
        XCTAssertNil(model.decisions["a"])
        XCTAssertEqual(model.decisions["b"], .queueForRecentlyDeleted)
        XCTAssertEqual(model.perform(.undo, inMonth: "2026-11"), "Nothing to undo in this month.")
    }

    func testSwipeTriageUnknownItemAndExhaustedMonth() {
        var model = SwipeTriageModel(items: [
            TriageItem(id: "only", monthKey: "2026-11", byteSize: 100, isScreenshot: false),
        ])

        XCTAssertEqual(model.perform(.keep, for: "missing"), "No photo selected.")
        XCTAssertEqual(model.decisions, [:])

        XCTAssertEqual(model.perform(.keep, inMonth: "2026-11"), "Kept photo. 0 left.")
        XCTAssertEqual(model.perform(.keep, inMonth: "2026-11"), "No photos left to review.")
    }

    func testSwipeTriageMapSwipeBoundariesAndDeadZone() {
        var model = SwipeTriageModel(items: [
            TriageItem(id: "a", monthKey: "2026-11", byteSize: 100, isScreenshot: false),
            TriageItem(id: "b", monthKey: "2026-11", byteSize: 200, isScreenshot: true),
        ])

        XCTAssertNil(model.mapSwipe(translationX: 0, threshold: 80, inMonth: "2026-11"))
        XCTAssertNil(model.mapSwipe(translationX: 79.9, threshold: 80, inMonth: "2026-11"))
        XCTAssertNil(model.mapSwipe(translationX: -79.9, threshold: 80, inMonth: "2026-11"))
        XCTAssertNil(model.mapSwipe(translationX: -120, threshold: 0, inMonth: "2026-11"))
        XCTAssertNil(model.mapSwipe(translationX: .nan, threshold: 80, inMonth: "2026-11"))
        XCTAssertEqual(model.remainingCount(inMonth: "2026-11"), 2)

        XCTAssertEqual(
            model.mapSwipe(translationX: -80, threshold: 80, inMonth: "2026-11"),
            "Queued for Recently Deleted. 1 left."
        )
        XCTAssertEqual(
            model.mapSwipe(translationX: 80, threshold: 80, inMonth: "2026-11"),
            "Kept photo. 0 left."
        )
        XCTAssertNil(model.mapSwipe(translationX: -100, threshold: 80, inMonth: "2026-11"))
        XCTAssertEqual(model.queuedAssetIDs, ["a"])
        XCTAssertEqual(model.keptAssetIDs, ["b"])
    }

    func testTriageCodableRoundTrip() throws {
        let item = TriageItem(id: "asset-1", monthKey: "2026-11", byteSize: 1_234_567, isScreenshot: true)
        let data = try JSONEncoder().encode(item)
        let decoded = try JSONDecoder().decode(TriageItem.self, from: data)
        XCTAssertEqual(decoded, item)

        let decisionData = try JSONEncoder().encode(TriageDecision.queueForRecentlyDeleted)
        let decodedDecision = try JSONDecoder().decode(TriageDecision.self, from: decisionData)
        XCTAssertEqual(decodedDecision, .queueForRecentlyDeleted)
    }

    func testClearQueuedDecisionUnqueuesNewKeeperAndPreventsUndoFromRequeuing() {
        var model = SwipeTriageModel(items: [
            TriageItem(id: "A", monthKey: "2026-12", byteSize: 4_000_000, isScreenshot: false),
            TriageItem(id: "B", monthKey: "2026-12", byteSize: 3_800_000, isScreenshot: false),
        ])
        _ = model.perform(.queueForRecentlyDeleted, for: "A")
        _ = model.perform(.queueForRecentlyDeleted, for: "B")
        XCTAssertEqual(model.queuedAssetIDs, ["A", "B"])

        model.clearQueuedDecision(for: "A")
        XCTAssertNil(model.decisions["A"])
        XCTAssertEqual(model.queuedAssetIDs, ["B"])

        // Undo unqueues B and must never re-queue A after A was promoted to keeper.
        _ = model.perform(.undo)
        XCTAssertEqual(model.queuedAssetIDs, [])
        XCTAssertEqual(model.perform(.undo), "Nothing to undo.")
        XCTAssertNil(model.decisions["A"])
    }

    // MARK: - ReviewPromptPolicy

    func testReviewPromptPolicyAllowsAtAndAboveMinimumInProduction() {
        XCTAssertEqual(ReviewPromptPolicy.minimumVerifiedSavedBytes, 100_000_000)

        let exact = ReviewPromptContext(
            isDebugBuild: false,
            isTestFlightOrProvisioned: false,
            hasPromptedBefore: false,
            hadErrorOrCancellation: false,
            verifiedSavedBytes: 100_000_000
        )
        XCTAssertEqual(ReviewPromptPolicy.evaluate(exact), .requestReview)

        let above = ReviewPromptContext(
            isDebugBuild: false,
            isTestFlightOrProvisioned: false,
            hasPromptedBefore: false,
            hadErrorOrCancellation: false,
            verifiedSavedBytes: 250_000_000
        )
        XCTAssertEqual(ReviewPromptPolicy.evaluate(above), .requestReview)
    }

    func testReviewPromptPolicySuppressesUnsafeAndIneligibleContexts() {
        let debug = ReviewPromptContext(
            isDebugBuild: true,
            isTestFlightOrProvisioned: false,
            hasPromptedBefore: false,
            hadErrorOrCancellation: false,
            verifiedSavedBytes: 500_000_000
        )
        guard case .suppress = ReviewPromptPolicy.evaluate(debug) else {
            return XCTFail("Expected suppress for debug build")
        }

        let testFlight = ReviewPromptContext(
            isDebugBuild: false,
            isTestFlightOrProvisioned: true,
            hasPromptedBefore: false,
            hadErrorOrCancellation: false,
            verifiedSavedBytes: 500_000_000
        )
        guard case .suppress = ReviewPromptPolicy.evaluate(testFlight) else {
            return XCTFail("Expected suppress for TestFlight/provisioned build")
        }

        let alreadyPrompted = ReviewPromptContext(
            isDebugBuild: false,
            isTestFlightOrProvisioned: false,
            hasPromptedBefore: true,
            hadErrorOrCancellation: false,
            verifiedSavedBytes: 500_000_000
        )
        guard case .suppress = ReviewPromptPolicy.evaluate(alreadyPrompted) else {
            return XCTFail("Expected suppress when already prompted")
        }

        let errored = ReviewPromptContext(
            isDebugBuild: false,
            isTestFlightOrProvisioned: false,
            hasPromptedBefore: false,
            hadErrorOrCancellation: true,
            verifiedSavedBytes: 500_000_000
        )
        guard case .suppress = ReviewPromptPolicy.evaluate(errored) else {
            return XCTFail("Expected suppress after error or cancellation")
        }

        let tooSmall = ReviewPromptContext(
            isDebugBuild: false,
            isTestFlightOrProvisioned: false,
            hasPromptedBefore: false,
            hadErrorOrCancellation: false,
            verifiedSavedBytes: 99_999_999
        )
        guard case .suppress = ReviewPromptPolicy.evaluate(tooSmall) else {
            return XCTFail("Expected suppress below minimum verified savings")
        }
    }
}
