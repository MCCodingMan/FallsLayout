#!/usr/bin/env python3
"""提取实际位置引擎和任务调度器验证增量计算，不维护另一份实现。"""
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[1]
# 直接读取拆分后的数值内核和任务调度器；切片函数与内核同文件，避免依赖声明顺序或注释边界。
# 业务视图仍不参与这些确定性检查，各源码文件均完整保留自己的 import。
source_directory = root / "Sources/FallsLayout"
source = "\n".join((source_directory / name).read_text() for name in
                   ("FallsPositions.swift", "FallsPositionCache.swift", "FallsReordering.swift"))
checks = r'''
@main
struct Checks {
    /// 有界等待异步发布，测试只检查数值结果，不把耗时或模拟器表现当作帧率指标。
    @MainActor static func waitFor(_ condition: () -> Bool) async throws {
        for _ in 0..<1000 {
            if condition() { return }
            try await Task.sleep(nanoseconds: 2_000_000)
        }
        assertionFailure("异步布局没有按期发布预期版本")
    }

    /// 所有列、位置和总尺寸都必须与全量重算一致，而不只比较某一项的高度。
    private static func same(_ actual: FallsPositions, _ expected: FallsPositions) {
        assert(actual.frames == expected.frames)
        assert(actual.columnIndices == expected.columnIndices)
        assert(actual.size == expected.size)
    }

    // 逐个尝试落点，用真实重排结果验证选列、行间距、首尾插入和滚动偏移。
    private static func checkReordering() throws {
        let heights = (0..<36).map { CGFloat(50 + ($0 * 17) % 49) }
        for columns in [1, 2, 5] {
            let original = try FallsPositions(heights: heights, width: 402, columns: columns, spacing: 8)
            for source in heights.indices {
                for destination in heights.indices {
                    var moved = heights
                    moved.insert(moved.remove(at: source), at: destination)
                    let result = try FallsPositions(heights: moved, width: 402, columns: columns, spacing: 8)
                    let frame = result.frames[destination]
                    let top = max(0, frame.midY - 125.5)
                    let viewport = top...(top + 300)
                    let window = FallsDropWindow(positions: original, source: source,
                                                 range: (top - 150)...(top + 450))
                    let index = window.insertionIndex(near: CGPoint(x: frame.midX, y: frame.midY),
                                                      viewport: viewport)
                    precondition(index == destination, "预留位置和实际落点不一致")
                    let preview = window.project(index, in: original)
                    var ids = Array(heights.indices)
                    ids.insert(ids.remove(at: source), at: destination)
                    precondition(preview.frames[source] == frame)
                    for distance: CGFloat in [0, 100] {
                        let range = (top - distance)...(top + 300 + distance)
                        let visible = result.indices(in: range)
                        precondition(preview.indices(in: range) == visible.map { ids[$0] })
                        for i in visible { precondition(preview.frames[ids[i]] == result.frames[i]) }
                    }
                    if result.size.height <= window.range.upperBound {
                        precondition(preview.height == result.size.height)
                    }
                }
            }
        }
        // 超高卡片覆盖视口且没有插入点，不能套用移除源项后的列底。
        let tall = try FallsPositions(heights: [55, 80, 50, 2000, 110], width: 400, columns: 1, spacing: 8)
        let middle: ClosedRange<CGFloat> = 800...1200
        let window = FallsDropWindow(positions: tall, source: 0, range: middle)
        let fallback = window.insertionIndex(near: CGPoint(x: 200, y: 1000), viewport: middle)
        precondition(fallback == 0)
        let unchanged = window.project(fallback, in: tall)
        precondition(unchanged.indices(in: middle) == [3] && unchanged.frames[3] == tall.frames[3])

        // 连续下滚、回填已滚过的前缀、反向滚动和到达尾部，均以正式布局为准。
        var long = (0..<10_000).map { CGFloat(50 + ($0 * 7) % 57) }
        let source = 8
        var positions = try FallsPositions(heights: long, width: 402, columns: 5, spacing: 8)
        var previous: FallsDropWindow?
        for (target, changed) in [(300, 300), (500, 510), (700, 80), (450, 450), (9999, 9999)] {
            long[changed] += 71
            positions = try FallsPositions(heights: long, width: 402, columns: 5, spacing: 8,
                                           previous: positions, from: changed)
            var ids = Array(long.indices)
            ids.insert(ids.remove(at: source), at: target)
            let result = try FallsPositions(heights: ids.map { long[$0] }, width: 402, columns: 5, spacing: 8)
            let frame = result.frames[target]
            let range = (frame.midY - 450)...(frame.midY + 450)
            let window = FallsDropWindow(positions: positions, source: source, range: range, previous: previous)
            let index = window.insertionIndex(near: CGPoint(x: frame.midX, y: frame.midY), viewport: range)
            precondition(index == target)
            let preview = window.project(index, in: positions)
            precondition(preview.order.count < 100)
            let visible = result.indices(in: range)
            precondition(preview.indices(in: range) == visible.map { ids[$0] })
            for i in visible { precondition(preview.frames[ids[i]] == result.frames[i]) }
            previous = window
        }
        print("PASS: 10,000 项拖动换窗、回填、反向滚动和末尾落点")
        var drag = FallsDrag(id: 7, source: 3, destination: 3,
                             origin: CGRect(x: 10, y: 100, width: 60, height: 80),
                             start: CGPoint(x: 20, y: 110), location: CGPoint(x: 80, y: 20))
        precondition(drag.speed(in: 600) < 0)
        precondition(drag.frame(at: 1200).minY == 1210)
        drag.location.y = 300
        precondition(drag.speed(in: 600) == 0)
        drag.location.y = 600
        precondition(drag.speed(in: 600) == 420)
        print("PASS: 3,888 个插入位置、跟手坐标和边缘滚动方向")
    }

    @MainActor static func main() async throws {
        try checkReordering()
        var heights: [CGFloat] = (0..<10_000).map { (index: Int) -> CGFloat in
            if index.isMultiple(of: 37) { return 2000 }
            return CGFloat(120 + (index % 5) * 35)
        }
        var current = try FallsPositions(heights: heights, width: 390, columns: 2, spacing: 12)
        // 从顶部、中部、末尾更新，以及一批中多个索引变化；验证前缀完全复用。
        for changed in [[5000], [9999], [0], [123, 4567, 8765]] {
            let first = changed.min()!
            let old = current
            for index in changed { heights[index] += 73 }
            current = try FallsPositions(heights: heights, width: 390, columns: 2, spacing: 12,
                                         previous: old, from: first)
            let full = try FallsPositions(heights: heights, width: 390, columns: 2, spacing: 12)
            same(current, full)
            assert(current.recalculatedFrom == first)
            assert(Array(current.frames[..<first]) == Array(old.frames[..<first]))
            // 未改变项的高度不因前面卡片增高而改变，允许列和 x/y 重新分配。
            for index in heights.indices where !changed.contains(index) {
                assert(current.frames[index].height == old.frames[index].height)
            }
        }
        // 数据追加仅排新后缀，删除保留前缀；改变列宽必须重新排列全部元素。
        var appended = heights + [80, 700, 120]
        let extended = try FallsPositions(heights: appended, width: 390, columns: 2, spacing: 12,
                                         previous: current, from: heights.count)
        same(extended, try FallsPositions(heights: appended, width: 390, columns: 2, spacing: 12))
        assert(extended.recalculatedFrom == 10_000)
        appended = Array(appended.prefix(100))
        let shortened = try FallsPositions(heights: appended, width: 390, columns: 2, spacing: 12,
                                          previous: extended, from: 100)
        same(shortened, try FallsPositions(heights: appended, width: 390, columns: 2, spacing: 12))
        let resized = try FallsPositions(heights: appended, width: 768, columns: 3, spacing: 12,
                                        previous: shortened, from: 50)
        assert(resized.recalculatedFrom == 0)
        same(resized, try FallsPositions(heights: appended, width: 768, columns: 3, spacing: 12))
        let empty = try FallsPositions(heights: [], width: 390, columns: 2, spacing: 12,
                                      previous: current, from: 0)
        assert(empty.size.height == 0 && empty.indices(in: 0...844).isEmpty)
        let narrow = try FallsPositions(heights: [.nan, -10, 100], width: 1, columns: 3, spacing: 12)
        assert(narrow.frames.allSatisfy { $0.width >= 0 && $0.height.isFinite && $0.height > 0 })
        // 单列压缩存储必须保持逐项 CGRect、尾间距、相交边界及增量前缀。
        let rows: [CGFloat] = [100.25, 230.5, .nan, -5, 3000, 43]
        let single = try FallsPositions(heights: rows, width: 390, columns: 1, spacing: 12)
        var y: CGFloat = 12
        let expectedHeights: [CGFloat] = [100.25, 230.5, 1, 1, 3000, 43]
        for (i, height) in expectedHeights.enumerated() {
            let expected = CGRect(x: 12, y: y, width: 366, height: height)
            assert(single.frames[i] == expected)
            assert(single.indices(in: y...expected.maxY) == [i])
            y = expected.maxY + 12
        }
        assert(single.size.height == y)
        assert(single.indices(in: 113...124).isEmpty)
        assert(single.indices(in: 112.25...124.25) == [0, 1])
        for (start, values) in [(2, [100.25, 230.5, 99]), (6, rows + [90]), (0, [])] {
            let incremental = try FallsPositions(heights: values, width: 390, columns: 1, spacing: 12,
                                                 previous: single, from: start)
            assert(incremental.recalculatedFrom == start)
            same(incremental, try FallsPositions(heights: values, width: 390, columns: 1, spacing: 12))
        }
        // 沿整个内容查询，与暴力相交结果核对，覆盖长卡片和越界滚动。
        for offset in stride(from: CGFloat(-100), through: current.size.height + 100, by: 1379) {
            let range = offset...(offset + 844)
            let expected = current.frames.indices.filter {
                current.frames[$0].maxY >= range.lowerBound && current.frames[$0].minY <= range.upperBound
            }
            assert(current.indices(in: range) == expected)
        }
        let selected = [1, 3, 7, 8, 12, 99]
        for lower in 0...selected.count {
            for upper in lower...selected.count {
                let slice = selected[lower..<upper]
                for boundary in [0, 3, 8, 100] {
                    let split = fallsPartition(slice, at: boundary)
                    assert(Array(slice[..<split]) == slice.filter { $0 < boundary })
                    assert(Array(slice[split...]) == slice.filter { $0 >= boundary })
                }
            }
        }
        // 实际调度器：不变高度不发布新版本，中部高度变化必须复用前缀。
        let cache = FallsPositionCache()
        // 模拟视图接收结果，验证回调交付的快照就是引擎已提交的最新版本。
        var deliveredRevision: UUID?
        cache.onPositions = { deliveredRevision = $0.revision }
        cache.configure(heights: heights, width: 390, columns: 2, spacing: 12)
        try await waitFor { cache.positions != nil }
        assert(deliveredRevision == cache.positions!.revision)
        let revision = cache.positions!.revision
        cache.updateHeight(heights[5000], at: 5000)
        await Task.yield()
        assert(cache.positions!.revision == revision)
        heights[5000] += 90
        cache.updateHeight(heights[5000], at: 5000)
        try await waitFor { cache.positions?.frames[5000].height == heights[5000] }
        assert(cache.positions!.recalculatedFrom == 5000)
        assert(deliveredRevision == cache.positions!.revision)
        same(cache.positions!, try FallsPositions(heights: heights, width: 390, columns: 2, spacing: 12))
        // 计算中提交更早变化，最终结果必须包含两批变化，不能让旧版本覆盖新值。
        heights[9500] += 300
        cache.updateHeight(heights[9500], at: 9500)
        await Task.yield()
        heights[100] += 222
        cache.updateHeight(heights[100], at: 100)
        try await waitFor { cache.positions?.frames[100].height == heights[100] }
        same(cache.positions!, try FallsPositions(heights: heights, width: 390, columns: 2, spacing: 12))
        // 离开时取消，重新进入恢复；新配置也不能被仍在返回的旧任务污染。
        heights[8000] += 111
        cache.updateHeight(heights[8000], at: 8000)
        cache.cancel()
        // 模拟视图退出解除回调；后续计算仍可完成，但不能再交付到已离开的视图。
        cache.onPositions = nil
        let lastDeliveredRevision = deliveredRevision
        cache.configure(heights: Array(heights.prefix(120)), width: 500, columns: 3, spacing: 8)
        try await waitFor { cache.positions?.frames.count == 120 && cache.positions?.width == 500 }
        assert(deliveredRevision == lastDeliveredRevision)
        same(cache.positions!, try FallsPositions(heights: Array(heights.prefix(120)), width: 500, columns: 3, spacing: 8))
        cache.cancel()
        print("PASS: 单列坐标和边界、10,000 项增量/全量等价、前缀复用、后续高度不变、追加删除、宽度变化、可见查询、批次合并及取消恢复")
        print("索引 5000 变化仅重排 5000 项；追加 3 项仅重排 3 项。")
    }
}
'''
# 编译与运行真实调度器；所有临时文件及模块缓存退出后自动清理。
with tempfile.TemporaryDirectory(prefix="falls-incremental-check-") as directory:
    swift_file = Path(directory) / "main.swift"
    executable = Path(directory) / "check"
    swift_file.write_text("import Foundation\nimport CoreGraphics\nimport SwiftUI\n"
                          + source + checks)
    subprocess.run(["xcrun", "swiftc", "-parse-as-library", "-module-cache-path", directory + "/cache",
                    str(swift_file), "-o", str(executable)], check=True)
    subprocess.run([str(executable)], check=True)
