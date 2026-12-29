import SwiftUI

/// 位置变化只交给 Layout，卡片树只需要稳定下标和列宽。无下标的子视图是锚点标记。
struct FallsIndexKey: LayoutValueKey {
    static let defaultValue: Int? = nil
}

/// 只测量与摆放外部筛选的子视图，离屏尺寸来自已提交的位置快照。
@available(iOS 16.0, macOS 13.0, *)
struct FallsLayout: Layout {
    let positions: FallsPositions
    let correctionOffset: CGFloat
    let preview: FallsPreview?
    let lifted: Int?
    let onMeasure: @MainActor @Sendable ([(Int, CGSize)], CGFloat) -> Void

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        // 即使当前没有子视图，也保持完整滚动范围，支持快速滚动到尚未挂载的位置。
        var size = positions.size
        if let preview { size.height = preview.height }
        // 单列中新进入的最后一项只会改变后方内容的位置。把高度差计入本次布局。
        if positions.columns == 1,
           let last = subviews.last(where: { $0[FallsIndexKey.self] != nil }),
           let index = last[FallsIndexKey.self] {
            let frame = positions.frames[index]
            let height = last.sizeThatFits(ProposedViewSize(width: frame.width, height: nil)).height
            if height.isFinite, height > 0, abs(height - frame.height) >= fallsMeasurementEpsilon {
                size.height += max(1, height) - frame.height
            }
        }
        return size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var sizes: [(Int, CGSize)] = []
        sizes.reserveCapacity(subviews.count)
        for subview in subviews {
            // 所有位置均在完整内容坐标系中；bounds 原点用于正确处理外部容器偏移。
            let index = subview[FallsIndexKey.self]
            // 拖动项固定在原位置，由自身的偏移跟手，预留位置供松手动画使用。
            let frame = index.map { i in
                i == lifted ? positions.frames[i] : (preview?.frames[i] ?? positions.frames[i])
            }
                ?? CGRect(x: 0, y: correctionOffset, width: 1, height: 1)
            // 以同一列宽测量和摆放，高度由内容决定。锚点标记不参与测量。
            let itemProposal = ProposedViewSize(width: frame.width, height: nil)
            if let index {
                sizes.append((index, subview.sizeThatFits(itemProposal)))
            }
            let origin = frame.origin
            subview.place(at: CGPoint(x: bounds.minX + origin.x, y: bounds.minY + origin.y),
                          anchor: .topLeading, proposal: itemProposal)
        }
        // 布局结束后一次交付，避免在布局中写入视图状态。
        if !sizes.isEmpty {
            Task { @MainActor [onMeasure, sizes] in onMeasure(sizes, bounds.height) }
        }
    }
}
