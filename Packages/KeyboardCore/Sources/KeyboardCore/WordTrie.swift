import Foundation

/// A compact, cache-friendly, flat array-backed Compressed Sparse Row (CSR) Trie
/// storing dictionary words and apostrophe-less contractions for fast spatial beam search
/// and O(L) prefix-extension rank lookups.
struct WordTrie: Sendable {
    /// 24-byte value-type Trie node stored contiguously with zero per-node heap allocations.
    struct Node: Sendable {
        var edgeStart: UInt32
        /// Index into the backing word entries array, or `-1` if this node is not a word end.
        var bestWordIndex: Int32
        /// Index into the backing apostrophe-less contraction entries array, or `-1` if none.
        var bestContractionIndex: Int32
        /// Minimum rank across this node (word or contraction) and all descendants (`Int32.max` if none).
        /// Used as an exact admissible lower bound for A* beam search pruning.
        var bestSubtreeRank: Int32
        /// Minimum rank among proper descendant plain words (`Int32.max` if none).
        /// Enables O(L) `unfinishedWordScore` lookups without scanning prefix slices.
        var bestWordExtensionRank: Int32
        var edgeCount: UInt16
        var reserved: UInt16 = 0
    }

    struct KeyInput {
        var key: String
        var index: Int32
        var rank: Int32
    }

    private struct MergeItem {
        var byteStart: UInt32
        var byteLength: UInt16
        var wordIndex: Int32
        var wordRank: Int32
        var contractionIndex: Int32
        var contractionRank: Int32
    }

    let nodes: [Node]
    let edgeLabels: [UInt8]
    let edgeTargets: [UInt32]

    var isEmpty: Bool {
        nodes.count <= 1 && (nodes.first?.bestWordIndex ?? -1) < 0 && (nodes.first?.bestContractionIndex ?? -1) < 0
    }

    /// Approximate resident memory of the flat Trie arrays in bytes.
    var memoryFootprintBytes: Int {
        nodes.count * MemoryLayout<Node>.stride
            + edgeLabels.count * MemoryLayout<UInt8>.stride
            + edgeTargets.count * MemoryLayout<UInt32>.stride
    }

    static let empty = WordTrie()

    private init() {
        nodes = [Node(
            edgeStart: 0,
            bestWordIndex: -1,
            bestContractionIndex: -1,
            bestSubtreeRank: Int32.max,
            bestWordExtensionRank: Int32.max,
            edgeCount: 0
        )]
        edgeLabels = []
        edgeTargets = []
    }

    /// Builds a compact CSR Trie from sorted word entries and sorted apostrophe-less contraction entries.
    /// Both input slices must be sorted by `key` ascending (and may contain duplicate keys with different ranks).
    init(sortedWords: [KeyInput], sortedContractions: [KeyInput]) {
        guard !sortedWords.isEmpty || !sortedContractions.isEmpty else {
            self = .empty
            return
        }

        // Deduplicate each sorted stream keeping the lowest rank per key, and merge into one flat UTF-8 buffer.
        var keyBytes: [UInt8] = []
        keyBytes.reserveCapacity((sortedWords.count + sortedContractions.count) * 7)
        var items: [MergeItem] = []
        items.reserveCapacity(sortedWords.count + sortedContractions.count)

        var w = 0
        var c = 0
        var hasNonASCII = false

        func consumeBest(in list: [KeyInput], from start: inout Int) -> (key: String, index: Int32, rank: Int32) {
            let key = list[start].key
            var bestIndex = list[start].index
            var bestRank = list[start].rank
            start += 1
            while start < list.count && list[start].key == key {
                if list[start].rank < bestRank {
                    bestRank = list[start].rank
                    bestIndex = list[start].index
                }
                start += 1
            }
            return (key, bestIndex, bestRank)
        }

        func appendItem(
            key: String,
            wordIndex: Int32,
            wordRank: Int32,
            contractionIndex: Int32,
            contractionRank: Int32
        ) {
            let utf8 = key.utf8
            guard utf8.count <= Int(UInt16.max) else { return }
            let start = UInt32(keyBytes.count)
            for byte in utf8 {
                if byte >= 0x80 { hasNonASCII = true }
                keyBytes.append(byte)
            }
            items.append(MergeItem(
                byteStart: start,
                byteLength: UInt16(utf8.count),
                wordIndex: wordIndex,
                wordRank: wordRank,
                contractionIndex: contractionIndex,
                contractionRank: contractionRank
            ))
        }

        while w < sortedWords.count || c < sortedContractions.count {
            if c >= sortedContractions.count {
                let word = consumeBest(in: sortedWords, from: &w)
                appendItem(
                    key: word.key,
                    wordIndex: word.index,
                    wordRank: word.rank,
                    contractionIndex: -1,
                    contractionRank: Int32.max
                )
            } else if w >= sortedWords.count {
                let contraction = consumeBest(in: sortedContractions, from: &c)
                appendItem(
                    key: contraction.key,
                    wordIndex: -1,
                    wordRank: Int32.max,
                    contractionIndex: contraction.index,
                    contractionRank: contraction.rank
                )
            } else {
                let wKey = sortedWords[w].key
                let cKey = sortedContractions[c].key
                if wKey == cKey {
                    let word = consumeBest(in: sortedWords, from: &w)
                    let contraction = consumeBest(in: sortedContractions, from: &c)
                    appendItem(
                        key: word.key,
                        wordIndex: word.index,
                        wordRank: word.rank,
                        contractionIndex: contraction.index,
                        contractionRank: contraction.rank
                    )
                } else if wKey < cKey {
                    let word = consumeBest(in: sortedWords, from: &w)
                    appendItem(
                        key: word.key,
                        wordIndex: word.index,
                        wordRank: word.rank,
                        contractionIndex: -1,
                        contractionRank: Int32.max
                    )
                } else {
                    let contraction = consumeBest(in: sortedContractions, from: &c)
                    appendItem(
                        key: contraction.key,
                        wordIndex: -1,
                        wordRank: Int32.max,
                        contractionIndex: contraction.index,
                        contractionRank: contraction.rank
                    )
                }
            }
        }

        // For non-ASCII custom word lists, ensure exact UTF-8 byte lexicographical order.
        if hasNonASCII {
            items.sort { lhs, rhs in
                let len = min(Int(lhs.byteLength), Int(rhs.byteLength))
                let lStart = Int(lhs.byteStart)
                let rStart = Int(rhs.byteStart)
                for offset in 0..<len {
                    let lb = keyBytes[lStart + offset]
                    let rb = keyBytes[rStart + offset]
                    if lb != rb { return lb < rb }
                }
                return lhs.byteLength < rhs.byteLength
            }
        }

        var nodes: [Node] = []
        var edgeLabels: [UInt8] = []
        var edgeTargets: [UInt32] = []
        let estimatedNodes = max(16, items.count * 5 / 2)
        nodes.reserveCapacity(estimatedNodes)
        edgeLabels.reserveCapacity(estimatedNodes)
        edgeTargets.reserveCapacity(estimatedNodes)

        var spanStack: [(byte: UInt8, start: Int, end: Int)] = []
        spanStack.reserveCapacity(256)

        @discardableResult
        func buildNode(range: Range<Int>, depth: Int) -> (nodeID: UInt32, bestAnyRank: Int32, bestWordRank: Int32) {
            let nodeID = UInt32(nodes.count)
            nodes.append(Node(
                edgeStart: 0,
                bestWordIndex: -1,
                bestContractionIndex: -1,
                bestSubtreeRank: Int32.max,
                bestWordExtensionRank: Int32.max,
                edgeCount: 0
            ))

            var index = range.lowerBound
            var ownWordIndex: Int32 = -1
            var ownWordRank: Int32 = Int32.max
            var ownContractionIndex: Int32 = -1
            var ownContractionRank: Int32 = Int32.max

            while index < range.upperBound && Int(items[index].byteLength) == depth {
                let item = items[index]
                if item.wordRank < ownWordRank {
                    ownWordRank = item.wordRank
                    ownWordIndex = item.wordIndex
                }
                if item.contractionRank < ownContractionRank {
                    ownContractionRank = item.contractionRank
                    ownContractionIndex = item.contractionIndex
                }
                index += 1
            }

            let stackMark = spanStack.count
            while index < range.upperBound {
                let byte = keyBytes[Int(items[index].byteStart) + depth]
                let runStart = index
                index += 1
                while index < range.upperBound && keyBytes[Int(items[index].byteStart) + depth] == byte {
                    index += 1
                }
                spanStack.append((byte: byte, start: runStart, end: index))
            }

            let childCount = spanStack.count - stackMark
            let edgeStart = UInt32(edgeLabels.count)
            if childCount > 0 {
                for offset in 0..<childCount {
                    edgeLabels.append(spanStack[stackMark + offset].byte)
                    edgeTargets.append(0)
                }
            }

            var minChildAnyRank: Int32 = Int32.max
            var minChildWordRank: Int32 = Int32.max

            for offset in 0..<childCount {
                let span = spanStack[stackMark + offset]
                let child = buildNode(range: span.start..<span.end, depth: depth + 1)
                edgeTargets[Int(edgeStart) + offset] = child.nodeID
                if child.bestAnyRank < minChildAnyRank {
                    minChildAnyRank = child.bestAnyRank
                }
                if child.bestWordRank < minChildWordRank {
                    minChildWordRank = child.bestWordRank
                }
            }

            spanStack.removeSubrange(stackMark...)

            let bestAnyRank = min(min(ownWordRank, ownContractionRank), minChildAnyRank)
            let bestWordRank = min(ownWordRank, minChildWordRank)
            nodes[Int(nodeID)] = Node(
                edgeStart: edgeStart,
                bestWordIndex: ownWordIndex,
                bestContractionIndex: ownContractionIndex,
                bestSubtreeRank: bestAnyRank,
                bestWordExtensionRank: minChildWordRank,
                edgeCount: UInt16(childCount)
            )
            return (nodeID, bestAnyRank, bestWordRank)
        }

        _ = buildNode(range: 0..<items.count, depth: 0)
        self.nodes = nodes
        self.edgeLabels = edgeLabels
        self.edgeTargets = edgeTargets
    }

    @inline(__always)
    func child(of nodeID: UInt32, for byte: UInt8) -> UInt32? {
        let node = nodes[Int(nodeID)]
        let start = Int(node.edgeStart)
        let count = Int(node.edgeCount)
        if count <= 8 {
            for offset in 0..<count {
                let label = edgeLabels[start + offset]
                if label == byte {
                    return edgeTargets[start + offset]
                }
                if label > byte {
                    return nil
                }
            }
            return nil
        }
        var low = start
        var high = start + count
        while low < high {
            let mid = (low + high) >> 1
            let label = edgeLabels[mid]
            if label == byte {
                return edgeTargets[mid]
            } else if label < byte {
                low = mid + 1
            } else {
                high = mid
            }
        }
        return nil
    }

    func node(for key: String) -> UInt32? {
        var current: UInt32 = 0
        for byte in key.utf8 {
            guard let next = child(of: current, for: byte) else { return nil }
            current = next
        }
        return current
    }

    func node(for bytes: [UInt8]) -> UInt32? {
        var current: UInt32 = 0
        for byte in bytes {
            guard let next = child(of: current, for: byte) else { return nil }
            current = next
        }
        return current
    }

    /// Returns the lowest rank among all proper descendant plain words of `key`, or `nil` if none exist.
    func bestWordExtensionRank(for key: String) -> Int? {
        guard let nodeID = node(for: key) else { return nil }
        let rank = nodes[Int(nodeID)].bestWordExtensionRank
        return rank == Int32.max ? nil : Int(rank)
    }
}
