import Foundation

/// A normalized media candidate evaluated by `SimilarityClusterer` using an on-device feature print.
public struct FeaturePrintCandidate: Sendable, Equatable, Identifiable {
    public let id: String
    public let vector: [Float]
    public let sharpnessScore: Double
    public let pixelWidth: Int
    public let pixelHeight: Int
    public let fileBytes: Int64

    public init(
        id: String,
        vector: [Float],
        sharpnessScore: Double,
        pixelWidth: Int,
        pixelHeight: Int,
        fileBytes: Int64
    ) {
        self.id = id
        self.vector = vector
        self.sharpnessScore = sharpnessScore
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.fileBytes = fileBytes
    }

    /// Total pixel area clamped to non-negative dimensions.
    public var pixelArea: Int64 {
        Int64(max(0, pixelWidth)) * Int64(max(0, pixelHeight))
    }
}

/// A deterministic cluster of visually similar media with one chosen keeper.
public struct SimilarityCluster: Sendable, Equatable, Identifiable {
    public var id: String { keeperID }
    public let keeperID: String
    public let duplicateIDs: [String]
    public let members: [FeaturePrintCandidate]

    public init(
        keeperID: String,
        duplicateIDs: [String],
        members: [FeaturePrintCandidate]
    ) {
        self.keeperID = keeperID
        self.duplicateIDs = duplicateIDs
        self.members = members
    }
}

/// Distance metric used when grouping feature-print vectors.
public enum SimilarityMetric: String, Sendable, Equatable {
    case cosineDistance
    case l2Distance
}

/// Deterministic connected-components clusterer for on-device similarity vectors.
public enum SimilarityClusterer: Sendable {
    /// Returns `1 - cosineSimilarity(a, b)` clamped to `[0, 2]`, or `nil` for empty, mismatched, or zero-magnitude vectors.
    public static func cosineDistance(_ a: [Float], _ b: [Float]) -> Float? {
        guard !a.isEmpty, a.count == b.count else {
            return nil
        }

        var dot: Double = 0
        var normASq: Double = 0
        var normBSq: Double = 0

        for idx in a.indices {
            let av = Double(a[idx])
            let bv = Double(b[idx])
            dot += av * bv
            normASq += av * av
            normBSq += bv * bv
        }

        guard normASq > 0, normBSq > 0, dot.isFinite, normASq.isFinite, normBSq.isFinite else {
            return nil
        }

        let denominator = normASq.squareRoot() * normBSq.squareRoot()
        guard denominator > 0, denominator.isFinite else {
            return nil
        }

        let similarity = min(1.0, max(-1.0, dot / denominator))
        return Float(1.0 - similarity)
    }

    /// Returns the Euclidean (L2) distance between `a` and `b`, or `nil` for empty or mismatched vectors.
    public static func l2Distance(_ a: [Float], _ b: [Float]) -> Float? {
        guard !a.isEmpty, a.count == b.count else {
            return nil
        }

        var sumSq: Double = 0
        for idx in a.indices {
            let diff = Double(a[idx]) - Double(b[idx])
            sumSq += diff * diff
        }

        guard sumSq.isFinite else {
            return nil
        }

        return Float(sumSq.squareRoot())
    }

    /// Groups candidates into connected components where pairwise distance is `<= threshold`.
    /// Input is sorted by `id` first so clustering and output order are completely deterministic.
    /// Keeper priority: highest `sharpnessScore` -> largest `pixelArea` -> largest `fileBytes` -> smallest `id`.
    public static func cluster(
        _ candidates: [FeaturePrintCandidate],
        metric: SimilarityMetric = .cosineDistance,
        threshold: Float = 0.08,
        includeSingletons: Bool = false
    ) -> [SimilarityCluster] {
        guard !candidates.isEmpty else {
            return []
        }

        let sortedCandidates = candidates.sorted { lhs, rhs in
            lhs.id < rhs.id
        }
        let count = sortedCandidates.count

        var parent = Array(0..<count)
        var rank = Array(repeating: 0, count: count)

        func find(_ x: Int) -> Int {
            var node = x
            while parent[node] != node {
                parent[node] = parent[parent[node]]
                node = parent[node]
            }
            return node
        }

        func union(_ a: Int, _ b: Int) {
            let rootA = find(a)
            let rootB = find(b)
            guard rootA != rootB else { return }

            if rank[rootA] < rank[rootB] {
                parent[rootA] = rootB
            } else if rank[rootA] > rank[rootB] {
                parent[rootB] = rootA
            } else {
                parent[rootB] = rootA
                rank[rootA] += 1
            }
        }

        if !threshold.isNaN, threshold >= 0 {
            for i in 0..<count {
                for j in (i + 1)..<count {
                    let distance: Float?
                    switch metric {
                    case .cosineDistance:
                        distance = cosineDistance(sortedCandidates[i].vector, sortedCandidates[j].vector)
                    case .l2Distance:
                        distance = l2Distance(sortedCandidates[i].vector, sortedCandidates[j].vector)
                    }

                    if let distance, distance <= threshold {
                        union(i, j)
                    }
                }
            }
        }

        var groupedIndices: [Int: [Int]] = [:]
        var rootOrder: [Int] = []
        for idx in 0..<count {
            let root = find(idx)
            if groupedIndices[root] == nil {
                rootOrder.append(root)
                groupedIndices[root] = [idx]
            } else {
                groupedIndices[root]?.append(idx)
            }
        }

        var clusters: [SimilarityCluster] = []
        for root in rootOrder {
            guard let indices = groupedIndices[root] else { continue }
            if !includeSingletons && indices.count < 2 {
                continue
            }

            let orderedMembers = indices
                .map { sortedCandidates[$0] }
                .sorted(by: isHigherKeeperPriority)

            guard let keeper = orderedMembers.first else { continue }
            let duplicates = orderedMembers.dropFirst().map(\.id)
            clusters.append(
                SimilarityCluster(
                    keeperID: keeper.id,
                    duplicateIDs: duplicates,
                    members: orderedMembers
                )
            )
        }

        return clusters.sorted { lhs, rhs in
            if lhs.keeperID != rhs.keeperID {
                return lhs.keeperID < rhs.keeperID
            }
            return lhs.duplicateIDs.lexicographicallyPrecedes(rhs.duplicateIDs)
        }
    }

    private static func isHigherKeeperPriority(
        _ lhs: FeaturePrintCandidate,
        _ rhs: FeaturePrintCandidate
    ) -> Bool {
        let lhsSharpness = lhs.sharpnessScore.isNaN ? -.infinity : lhs.sharpnessScore
        let rhsSharpness = rhs.sharpnessScore.isNaN ? -.infinity : rhs.sharpnessScore
        if lhsSharpness != rhsSharpness {
            return lhsSharpness > rhsSharpness
        }
        if lhs.pixelArea != rhs.pixelArea {
            return lhs.pixelArea > rhs.pixelArea
        }
        if lhs.fileBytes != rhs.fileBytes {
            return lhs.fileBytes > rhs.fileBytes
        }
        return lhs.id < rhs.id
    }
}
