import SwiftUI

/// 外层传入的视图和估算高度共同标识一份输入，普通测量回填无需比较整份 ID。
struct FallsLayoutContext: Equatable {
    let inputID: UUID
    let estimate: CGFloat
}

/// 高度缓存由主线程测量维护，位置缓存独立后台更新；body 只关联当前数据和已完成位置。
@available(iOS 16.0, macOS 13.0, *)
struct FallsMeasuredContent<Item: Identifiable, Content: View>: View {
    let items: [Item]
    let reorder: FallsReorderHandler<Item.ID>?
    @State private var displayedItems: [Item]?
    // 外层重新构造视图时更新标识，覆盖同 ID 的内容变化。内部位置回填沿用原标识。
    private let inputID = UUID()
    let width: CGFloat
    let viewportHeight: CGFloat
    let columns: Int
    let spacing: CGFloat
    let preloadDistance: CGFloat
    let content: (Item) -> Content
    @StateObject private var measurements = FallsMeasurements<Item.ID>()
    @StateObject private var tracking = FallsScrollTracking<Item.ID>()
    @State private var preparedContext: FallsLayoutContext?
    /// 视图只观察已提交的布局快照；引擎中的输入合并和任务调度不驱动界面更新。
    @State private var positions: FallsPositions?
    /// StateObject 仅稳定计算引擎的生命周期，引擎不发送对象变更通知。
    @StateObject private var cache = FallsPositionCache()
    /// 估计只占位；实际卡片高度始终由 SwiftUI 的自然布局决定。
    @ScaledMetric(relativeTo: .body) private var estimatedHeight: CGFloat = 160

    private var context: FallsLayoutContext {
        FallsLayoutContext(inputID: inputID, estimate: estimatedHeight)
    }

    private var columnWidth: CGFloat {
        let gap = min(spacing, max(0, width) / CGFloat(columns + 1))
        return max(0, (width - gap * CGFloat(columns + 1)) / CGFloat(columns))
    }

    var body: some View {
        Group {
            if let positions {
                // 旧快照在后台计算期间继续提供滚动内容；这里只包装业务数据，不重算 frame。
                FallsViewport(
                    published: FallsSnapshot(items: displayedItems ?? items, positions: positions),
                    reorder: reorder,
                    cache: cache,
                    viewportHeight: viewportHeight,
                    preloadDistance: preloadDistance,
                    content: content,
                    onMeasure: accept,
                    tracking: tracking
                )
            } else {
                // 首次位置尚未计算完成时提供轻量占位，避免布局计算期间出现完全空白。
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .onAppear {
            // 再次出现时先恢复已有快照，再继续处理退出期间尚未完成的脏区。
            positions = cache.positions
            prepareIfNeeded()
            cache.resume()
        }
        // 尾部追加即使没有新测量也要更新位置。
        .task(id: context) {
            prepareIfNeeded()
        }
        .onDisappear {
            // 解除对视图状态的引用，再取消任务；过期计算也受引擎任务身份校验保护。
            tracking.renderedTail = nil
            cache.onPositions = nil
            cache.cancel()
        }
    }

    /// 配置变更才遍历数据，用匹配当前排版条件的高度缓存生成输入；同宽追加支持前缀复用。
    private func prepareIfNeeded() {
        guard preparedContext != context || cache.onPositions == nil else { return }
        tracking.renderedTail = nil
        preparedContext = context
        // 排序期间让原卡片等到对应的位置就绪再一起移动，避免先套用旧下标的位置。
        let destination = $positions
        let displayed = $displayedItems
        let sortable = reorder != nil
        var pending = sortable ? items : nil
        let tracking = tracking
        cache.onPositions = { result in
            if !sortable, tracking.canReusePlacement(for: result) { return }
            if let next = pending {
                pending = nil
                withAnimation(displayed.wrappedValue == nil ? nil : fallsReorderAnimation) {
                    displayed.wrappedValue = next
                    destination.wrappedValue = result
                }
            } else {
                var transaction = Transaction()
                transaction.disablesAnimations = true
                withTransaction(transaction) { destination.wrappedValue = result }
            }
        }
        cache.configure(
            heights: measurements.heights(for: items, columnWidth: columnWidth, estimate: estimatedHeight),
            width: width,
            columns: columns,
            spacing: spacing
        )
        // 等高项互换不需要重新计算坐标。
        if let next = pending, !cache.hasPendingChanges {
            pending = nil
            withAnimation(fallsReorderAnimation) { displayedItems = next }
        }
    }

    /// 只接受当前输入的可见项。过期的摆放结果不能写入下一份数据。
    private func accept(_ sizes: [(Int, CGSize)], extent: CGFloat) {
        guard cache.onPositions != nil, preparedContext == context else { return }
        let positions = cache.positions
        for (index, size) in sizes where items.indices.contains(index) {
            if let displayedItems, !displayedItems.indices.contains(index) || displayedItems[index].id != items[index].id { continue }
            guard measurements.record(size, for: items[index].id, columnWidth: columnWidth) else { continue }
            if reorder == nil, let positions, positions.columns == 1, index == sizes.last?.0,
               positions.frames.indices.contains(index), positions.frames[index].minY > tracking.offset {
                tracking.renderedTail = FallsRenderedTail(
                    index: index, height: size.height, extent: extent, offset: tracking.offset,
                    bottom: tracking.offset + max(0, viewportHeight) + preloadDistance
                )
            }
            if tracking.offset > 1, tracking.pendingAnchor == nil, let positions,
               positions.frames.indices.contains(index),
               // 单列中只有位于锚点上方的高度变化才可能推动锚点。
               positions.columns != 1 || positions.frames[index].maxY < tracking.offset,
               abs(positions.frames[index].height - size.height) >= fallsMeasurementEpsilon,
               let first = positions.indices(in: tracking.offset...(tracking.offset + max(0, viewportHeight))).first,
               items.indices.contains(first) {
                tracking.pendingAnchor = FallsScrollAnchor(
                    id: items[first].id, index: first, screenY: positions.frames[first].minY - tracking.offset)
            }
            cache.updateHeight(size.height, at: index)
        }
    }
}
