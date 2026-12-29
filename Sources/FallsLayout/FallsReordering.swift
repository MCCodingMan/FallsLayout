import SwiftUI

struct FallsMove<ID: Hashable> {
    let id: ID
    let source: Int
    let destination: Int
}

struct FallsReorderHandler<ID: Hashable> {
    var canEdite = true
    var isEditing: Bool?
    let commit: (FallsMove<ID>) -> Void
}

struct FallsDrag<ID> {
    let id: ID
    let source: Int
    var destination: Int
    let origin: CGRect
    let start: CGPoint
    var location: CGPoint

    // 手指位置保留在视口中，只在摆放和命中测试时转换到内容坐标。
    func frame(at offset: CGFloat) -> CGRect {
        origin.offsetBy(dx: location.x - start.x, dy: location.y - start.y + offset)
    }

    func speed(in height: CGFloat) -> CGFloat {
        let edge = min(44, height / 2)
        guard edge > 0 else { return 0 }
        let distance = min(location.y, height - location.y)
        return (location.y < height / 2 ? -420 : 420) * max(0, 1 - max(0, distance) / edge)
    }
}

let fallsReorderAnimation = Animation.spring(response: 0.3, dampingFraction: 0.85)

/// 只存局部几何。所有下标仍指向正式数据，测高和视图身份无需转换。
struct FallsPreview {
    let source: Int
    let frames: [Int: CGRect]
    let order: [Int]
    let height: CGFloat

    func indices(in range: ClosedRange<CGFloat>) -> [Int] {
        order.filter { index in
            guard let frame = frames[index] else { return false }
            return frame.maxY >= range.lowerBound && frame.minY <= range.upperBound
        }
    }
}

/// 移走源卡片后，每次分配下一项前的最短列都是一个真实插入点。
/// 同一窗口内，手指移动只需挑选插入点，换位才重新投影。
struct FallsDropWindow {
    let revision: UUID
    let range: ClosedRange<CGFloat>
    private let source: Int
    private let first: Int
    private let initial: FallsColumnCursor
    private let centers: [CGPoint]
    private let halfHeight: CGFloat

    init(positions: FallsPositions, source: Int, range: ClosedRange<CGFloat>, previous: Self? = nil) {
        self.revision = positions.revision
        self.range = range
        self.source = source
        let frames = positions.frames
        let height = frames[source].height
        halfHeight = height / 2
        var start: Int
        var cursor: FallsColumnCursor
        // 继续向下时复用上个窗口的列底。移除了源项，所以 first 之前已用到原下标 first。
        if let previous, previous.source == source, previous.first > source,
           range.lowerBound >= previous.range.lowerBound,
           previous.revision == positions.revision ||
           (previous.revision == positions.previousRevision && positions.recalculatedFrom > previous.first) {
            start = previous.first
            cursor = previous.initial
        } else {
            // 源卡片前的位置不变。额外向上查询一个源高度，覆盖跨越上边界的插入点。
            let prefix = positions.indices(in: (range.lowerBound - height)...range.upperBound)
            start = min(source, prefix.first ?? source)
            cursor = FallsColumnCursor(positions: positions, before: start)
        }
        var slots: [CGPoint] = []
        var base = cursor
        for index in start..<frames.count {
            let column = cursor.shortest
            let y = cursor.bottoms[column]
            if y > range.upperBound { break }
            let next = index < source ? index : index + 1
            let nextHeight = next < frames.count ? frames[next].height : 0
            if slots.isEmpty, y + max(height, nextHeight) < range.lowerBound, next < frames.count {
                cursor.advance(column, height: nextHeight)
                continue
            }
            if slots.isEmpty {
                start = index
                base = cursor
            }
            slots.append(CGPoint(x: cursor.x(column) + positions.columnWidth / 2, y: y + halfHeight))
            if next < frames.count { cursor.advance(column, height: nextHeight) }
        }
        first = start
        initial = base
        centers = slots
    }

    func insertionIndex(near center: CGPoint, viewport: ClosedRange<CGFloat>) -> Int {
        var target = source
        var best = (CGFloat.infinity, CGFloat.infinity)
        for (offset, point) in centers.enumerated() {
            guard point.y + halfHeight > viewport.lowerBound, point.y - halfHeight < viewport.upperBound else { continue }
            let distance = (abs(point.x - center.x), abs(point.y - center.y))
            if distance < best {
                best = distance
                target = first + offset
            }
        }
        return target
    }

    func project(_ destination: Int, in positions: FallsPositions) -> FallsPreview {
        let frames = positions.frames
        // 未换位（包括超高卡片占满视口、没有候选插入点）时直接沿用正式坐标。
        if destination == source {
            let order = positions.indices(in: range)
            let original = Dictionary(uniqueKeysWithValues: order.map { ($0, frames[$0]) })
            return FallsPreview(source: source, frames: original, order: order, height: positions.size.height)
        }
        var cursor = initial
        var projected: [Int: CGRect] = [:]
        var order: [Int] = []
        var extent = positions.size.height
        for index in first..<frames.count {
            let column = cursor.shortest
            let y = cursor.bottoms[column]
            if y > range.upperBound { break }
            // 先跳过插入位，再映射回未移动的数据下标。
            let removed = index < destination ? index : index - 1
            let original = index == destination ? source : (removed < source ? removed : removed + 1)
            let height = frames[original].height
            projected[original] = CGRect(x: cursor.x(column), y: y, width: positions.columnWidth, height: height)
            order.append(original)
            cursor.advance(column, height: height)
            if index == frames.count - 1 { extent = cursor.bottoms.max() ?? extent }
        }
        return FallsPreview(source: source, frames: projected, order: order, height: extent)
    }
}
