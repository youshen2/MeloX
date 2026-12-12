import Foundation

struct WatchPlaybackQueue {
    private(set) var songs: [WatchSong] = []
    private(set) var currentIndex = 0
    private(set) var isShuffled = false

    private(set) var shuffledOrder: [Int] = []
    private var shuffledPosition = 0

    var currentSong: WatchSong? {
        guard songs.indices.contains(currentIndex) else { return nil }
        return songs[currentIndex]
    }

    var playbackOrderIndices: [Int] {
        guard isShuffled, isValidShuffleOrder(shuffledOrder) else {
            return Array(songs.indices)
        }
        return shuffledOrder
    }

    mutating func replace(with songs: [WatchSong], startingAt index: Int, shuffleOrder: [Int]? = nil) {
        self.songs = songs
        currentIndex = songs.isEmpty ? 0 : min(max(index, 0), songs.count - 1)
        setShuffleOrder(shuffleOrder)
    }

    @discardableResult
    mutating func select(index: Int) -> Bool {
        guard songs.indices.contains(index) else { return false }
        currentIndex = index
        alignShufflePosition()
        return true
    }

    @discardableResult
    mutating func move(by offset: Int, wraps: Bool) -> Bool {
        let order = playbackOrderIndices
        guard !order.isEmpty else { return false }

        let position = isShuffled
            ? shuffledPosition
            : currentIndex
        var destination = position + offset
        if !order.indices.contains(destination) {
            guard wraps else { return false }
            destination = offset > 0 ? 0 : order.count - 1
        }

        if isShuffled {
            shuffledPosition = destination
            currentIndex = order[destination]
        } else {
            currentIndex = destination
        }
        return true
    }

    mutating func setShuffleOrder(_ order: [Int]?) {
        guard let order, isValidShuffleOrder(order) else {
            isShuffled = false
            shuffledOrder = []
            shuffledPosition = 0
            return
        }
        isShuffled = true
        shuffledOrder = order
        shuffledPosition = order.firstIndex(of: currentIndex) ?? 0
    }

    mutating func restore(
        songs: [WatchSong],
        currentIndex: Int,
        isShuffled: Bool,
        shuffledOrder: [Int]
    ) {
        self.songs = songs
        self.currentIndex = songs.isEmpty
            ? 0
            : min(max(currentIndex, 0), songs.count - 1)
        setShuffleOrder(isShuffled ? shuffledOrder : nil)
    }

    private mutating func alignShufflePosition() {
        guard isShuffled else { return }
        if let position = shuffledOrder.firstIndex(of: currentIndex) {
            shuffledPosition = position
        } else {
            setShuffleOrder(nil)
        }
    }

    private func isValidShuffleOrder(_ order: [Int]) -> Bool {
        order.count == songs.count
            && Set(order) == Set(songs.indices)
    }
}
