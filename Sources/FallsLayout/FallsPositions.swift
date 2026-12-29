import SwiftUI

/// 单列共享横坐标和列宽，只保存纵向位置与真实高度。多列保留原始 frame。
struct FallsFrames: RandomAccessCollection, Sendable, Equatable {
    struct Row: Sendable, Equatable {
        let y: CGFloat
        let height: CGFloat
    }

    let rows: [Row]
    let rectangles: [CGRect]
    let gap: CGFloat
    let width: CGFloat
    var startIndex: Int { 0 }
    var endIndex: Int { rows.isEmpty ? rectangles.count : rows.count }

    subscript(index: Int) -> CGRect {
        if rows.isEmpty { return rectangles[index] }
        let row = rows[index]
        return CGRect(x: gap, y: row.y, width: width, height: row.height)
    }
}

/// 后台任务只持有数值位置快照，不包含 Item、SwiftUI View 或主线程状态。
struct FallsPositions: Sendable {
    let revision = UUID()
    let previousRevision: UUID?
    let width: CGFloat
    let columns: Int
    let spacing: CGFloat
    let frames: FallsFrames
    var columnWidth: CGFloat { frames.width }
    let columnIndices: [[Int]]
    let size: CGSize
    /// 实际重排起点用于验证前缀复用，而不是把复制数组误报为重新布局。
    let recalculatedFrom: Int

    /// 复用旧位置前缀，后缀只读取传入的高度缓存，不重新构造或测量卡片。
    init(heights: [CGFloat], width: CGFloat, columns: Int, spacing: CGFloat,
         previous: FallsPositions? = nil, from firstChangedIndex: Int = 0) throws {
        try Task.checkCancellation()
        self.width = width.isFinite ? max(0, width) : 0
        self.columns = max(1, columns)
        self.spacing = spacing.isFinite ? max(0, spacing) : 0
        let gap = min(self.spacing, self.width / CGFloat(self.columns + 1))
        let columnWidth = max(0, (self.width - gap * CGFloat(self.columns + 1)) / CGFloat(self.columns))
        let reusable: FallsPositions?
        if let previous, previous.width == self.width,
           previous.columns == self.columns, previous.spacing == self.spacing {
            reusable = previous
        } else {
            reusable = nil
        }
        previousRevision = reusable?.revision
        let start = reusable.map { min(max(0, firstChangedIndex), min($0.frames.count, heights.count)) } ?? 0
        if self.columns == 1 {
            // 下标就是列内顺序。恢复前缀后顺序累加，无需维护另一份下标或做最短列分配。
            var rows = reusable?.frames.rows ?? []
            if rows.count > heights.count { rows.removeSubrange(heights.count...) }
            rows.reserveCapacity(heights.count)
            var y = start == 0 ? gap : rows[start - 1].y + rows[start - 1].height + gap
            for index in start..<heights.count {
                if index.isMultiple(of: 128) { try Task.checkCancellation() }
                let raw = heights[index]
                let height = raw.isFinite ? max(1, raw) : 1
                let row = FallsFrames.Row(y: y, height: height)
                if index < rows.count { rows[index] = row } else { rows.append(row) }
                y = y + height + gap
            }
            self.frames = FallsFrames(rows: rows, rectangles: [], gap: gap, width: columnWidth)
            self.columnIndices = []
            self.size = CGSize(width: self.width, height: heights.isEmpty ? 0 : y)
            self.recalculatedFrom = start
            return
        }
        var frames = reusable?.frames.rectangles ?? []
        var indices = reusable?.columnIndices ?? Array(repeating: [], count: self.columns)
        var bottoms = Array(repeating: gap, count: self.columns)
        // 每列二分找到前缀最后一项，由缓存 frame 恢复列底部，无需重排此前缀。
        for column in indices.indices {
            let split = fallsPartition(indices[column][...], at: start)
            indices[column].removeSubrange(split...)
            if let last = indices[column].last { bottoms[column] = frames[last].maxY + gap }
        }
        // 新旧快照通过写时复制隔离；数组复制仍有成本，但在后台完成。
        var cursor = FallsColumnCursor(bottoms: bottoms, gap: gap, width: columnWidth)
        frames.removeSubrange(start...)
        frames.reserveCapacity(heights.count)
        for index in start..<heights.count {
            if index.isMultiple(of: 128) { try Task.checkCancellation() }
            let column = cursor.shortest
            let raw = heights[index]
            let height = raw.isFinite ? max(1, raw) : 1
            let frame = CGRect(
                x: cursor.x(column),
                y: cursor.bottoms[column],
                width: columnWidth,
                height: height
            )
            frames.append(frame)
            indices[column].append(index)
            cursor.advance(column, height: height)
        }
        self.frames = FallsFrames(rows: [], rectangles: frames, gap: gap, width: columnWidth)
        self.columnIndices = indices
        self.size = CGSize(width: self.width, height: heights.isEmpty ? 0 : (cursor.bottoms.max() ?? 0))
        self.recalculatedFrom = start
    }

    /// 只查询纵向相交元素；每列 frame 互不重叠，因此上下边界均单调递增。
    func indices(in range: ClosedRange<CGFloat>) -> [Int] {
        // 预留一个小容量，减少滚动过程中可见项集合不断增长时的数组扩容。
        var result: [Int] = []
        result.reserveCapacity(min(frames.count, columns * 8))
        func collect<C: RandomAccessCollection>(_ column: C) where C.Element == Int, C.Index == Int {
            var lower = 0
            var upper = column.count
            // 找到第一个底部越过查询上边界的元素，长卡片也不会漏选。
            while lower < upper {
                let middle = (lower + upper) / 2
                if frames[column[middle]].maxY < range.lowerBound {
                    lower = middle + 1
                } else {
                    upper = middle
                }
            }
            // 到下一张卡片顶部超出下边界时即可停止，无需扫描后续数据。
            while lower < column.count {
                let index = column[lower]
                guard frames[index].minY <= range.upperBound else { break }
                result.append(index)
                lower += 1
            }
        }
        if columns == 1 {
            collect(frames.indices)
            return result
        }
        for column in columnIndices { collect(column) }
        // 保留数据顺序，避免不同列查询顺序影响 SwiftUI 身份及辅助功能阅读顺序。
        // 各列结果本身按数据下标无序；仅在有多个列且确实存在交错时排序。
        guard result.count > 1 else { return result }
        var isOrdered = true
        for index in 1..<result.count where result[index - 1] > result[index] {
            isOrdered = false
            break
        }
        return isOrdered ? result : result.sorted()
    }
}

/// 在有序的列索引切片中二分查找需要重排的后缀起点，返回原数组中的下标。
func fallsPartition(_ indices: ArraySlice<Int>, at value: Int) -> Int {
    var lower = indices.startIndex
    var upper = indices.endIndex
    while lower < upper {
        let middle = lower + (upper - lower) / 2
        if indices[middle] < value {
            lower = middle + 1
        } else {
            upper = middle
        }
    }
    return lower
}

/// 正式布局和拖动插入共用相同的列底、列间距及等高时的优先顺序。
struct FallsColumnCursor {
    var bottoms: [CGFloat]
    let gap: CGFloat
    let width: CGFloat

    init(bottoms: [CGFloat], gap: CGFloat, width: CGFloat) {
        self.bottoms = bottoms
        self.gap = gap
        self.width = width
    }

    init(positions: FallsPositions, before index: Int) {
        let gap = positions.frames.gap
        if positions.columns == 1 {
            bottoms = [positions.frames[index].minY]
        } else {
            bottoms = positions.columnIndices.map { indices in
                let end = fallsPartition(indices[...], at: index)
                return end == 0 ? gap : positions.frames[indices[end - 1]].maxY + gap
            }
        }
        self.gap = gap
        width = positions.columnWidth
    }

    var shortest: Int {
        var column = 0
        for candidate in 1..<bottoms.count where bottoms[candidate] < bottoms[column] {
            column = candidate
        }
        return column
    }

    func x(_ column: Int) -> CGFloat { gap + CGFloat(column) * (width + gap) }

    mutating func advance(_ column: Int, height: CGFloat) {
        bottoms[column] = bottoms[column] + height + gap
    }
}
