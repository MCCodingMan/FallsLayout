import SwiftUI

/// 合并主线程上的稀疏高度变化，后台串行计算后缀位置，主线程只回调最新结果。
/// ObservableObject 仅供 StateObject 管理生命周期，不通过其发布界面变化。
@MainActor
final class FallsPositionCache: ObservableObject {
    /// 最新快照用于增量前缀复用和视图重新出现时恢复，不自动发送通知。
    private(set) var positions: FallsPositions?
    /// 仅交付通过版本校验的结果；由视图决定如何写入状态，退出页面时解除回调。
    var onPositions: (@MainActor (FallsPositions) -> Void)?
    private var heights: [CGFloat] = []
    private var width: CGFloat = 0
    private var columns = 1
    private var spacing: CGFloat = 0
    private var firstDirtyIndex: Int?
    var hasPendingChanges: Bool { firstDirtyIndex != nil }
    private var version: UInt64 = 0
    private var worker: Task<Void, Never>?
    private var workerID = UUID()

    /// 数据或排版条件变化时准备数值输入；同宽追加复用前缀，列宽变化从零重排。
    func configure(
        heights newHeights: [CGFloat],
        width: CGFloat,
        columns: Int,
        spacing: CGFloat
    ) {
        var first: Int? = self.width == width && self.columns == columns && self.spacing == spacing ? nil : 0
        if first == nil {
            first = zip(heights, newHeights).enumerated().first { $0.element.0 != $0.element.1 }?.offset
            if first == nil, heights.count != newHeights.count { first = min(heights.count, newHeights.count) }
        }
        heights = newHeights
        self.width = width
        self.columns = columns
        self.spacing = spacing
        if let first {
            invalidate(from: first)
        } else if positions == nil {
            invalidate(from: 0)
        }
        resume()
    }

    /// 普通测量回填只访问变化下标；不用重新遍历所有 ID 或测量后续卡片。
    func updateHeight(_ height: CGFloat, at index: Int) {
        guard heights.indices.contains(index), heights[index] != height else { return }
        heights[index] = height
        invalidate(from: index)
        resume()
    }

    /// 在最新结果发布前保留最早脏位置；过期任务不能丢弃先前尚未应用的变化。
    private func invalidate(from index: Int) {
        firstDirtyIndex = min(firstDirtyIndex ?? index, index)
        version &+= 1
    }

    /// 同时只执行一个计算；新测量合并进待处理状态，不为每个叶子创建后台任务。
    func resume() {
        guard worker == nil, firstDirtyIndex != nil else { return }
        let runID = UUID()
        workerID = runID
        worker = Task(priority: .userInitiated) { [weak self] in
            guard let self else { return }
            while !Task.isCancelled, self.workerID == runID, let start = self.firstDirtyIndex {
                let requestedVersion = self.version
                do {
                    let result = try await Self.calculate(
                        heights: self.heights, width: self.width, columns: self.columns,
                        spacing: self.spacing, previous: self.positions, from: start
                    )
                    guard !Task.isCancelled, self.workerID == runID else { return }
                    guard self.version == requestedVersion else { continue }
                    self.firstDirtyIndex = nil
                    // 先保存完整结果供后续增量计算复用，再同步回调；两步之间没有挂起点。
                    self.positions = result
                    self.onPositions?(result)
                } catch {
                    // 内核仅抛取消错误；保留脏区，重新进入页面后可以恢复工作。
                    break
                }
            }
            if self.workerID == runID {
                self.worker = nil
            }
        }
    }

    /// 仅把数值快照带到并发执行器，沿用当前任务的优先级与取消状态。
    @concurrent
    private nonisolated static func calculate(
        heights: [CGFloat], width: CGFloat, columns: Int, spacing: CGFloat,
        previous: FallsPositions?, from start: Int
    ) async throws -> FallsPositions {
        try FallsPositions(heights: heights, width: width, columns: columns, spacing: spacing,
                           previous: previous, from: start)
    }

    /// 取消计算时换任务身份，防止旧任务晚返回后干扰重新出现的页面。
    func cancel() {
        worker?.cancel()
        worker = nil
        workerID = UUID()
        version &+= 1
    }
}
