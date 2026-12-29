import SwiftUI

/// 纯 SwiftUI 自适应瀑布流：仅限制列宽，卡片高度由内容测量后回填。
/// 内容离开保留区域后会从视图树移除；需要持久保存的编辑状态应放在外部模型中。
@available(iOS 16.0, macOS 13.0, *)
public struct LazyFallsView<Data: RandomAccessCollection, Content: View>: View where Data.Element: Identifiable {
    /// 数据只在布局快照生成时转换为数组，保证可见元素可以按整数下标访问。
    private let data: Data
    private var columns: Int
    private var spacing: CGFloat
    private var preloadDistance: CGFloat
    private let content: (Data.Element) -> Content

    private var reorder: FallsReorderHandler<Data.Element.ID>?

    /// 卡片无需提供高度；preloadDistance 为零时仅保留与当前估算可见区域相交的元素。
    public init(
        _ data: Data,
        columns: Int = 2,
        spacing: CGFloat = 8,
        preloadDistance: CGFloat = 100,
        @ViewBuilder content: @escaping (Data.Element) -> Content
    ) {
        self.data = data
        self.columns = columns
        self.spacing = spacing
        self.preloadDistance = preloadDistance
        self.content = content
    }

    /// 启用长按拖动排序。卡片 ID 必须唯一且稳定，松手时才写回顺序。
    public init(
        reorderable data: Binding<Data>,
        columns: Int = 2,
        spacing: CGFloat = 8,
        preloadDistance: CGFloat = 100,
        @ViewBuilder content: @escaping (Data.Element) -> Content
    ) where Data: MutableCollection & RangeReplaceableCollection {
        self.init(data.wrappedValue, columns: columns, spacing: spacing,
                  preloadDistance: preloadDistance, content: content)
        reorder = FallsReorderHandler { move in
            var items = data.wrappedValue
            guard items.count > max(move.source, move.destination),
                  items[items.index(items.startIndex, offsetBy: move.source)].id == move.id else { return }
            items.move(fromOffsets: IndexSet(integer: move.source),
                       toOffset: move.destination + (move.destination > move.source ? 1 : 0))
            data.wrappedValue = items
        }
    }

    public var body: some View {
        GeometryReader { geometry in
            // 测量状态独立于滚动状态：只有尺寸回填或外部输入变化时才重建位置快照。
            FallsMeasuredContent<Data.Element, Content>(
                items: Array(data),
                reorder: reorder,
                width: geometry.size.width,
                viewportHeight: geometry.size.height,
                columns: max(1, columns),
                spacing: spacing.isFinite ? max(0, spacing) : 0,
                preloadDistance: preloadDistance.isFinite ? max(0, preloadDistance) : 0,
                content: content)
            
        }
    }
}

@available(iOS 16.0, macOS 13.0, *)
public extension LazyFallsView {
    /// 设置列数，最少一列。
    func columns(_ count: Int) -> Self {
        var view = self
        view.columns = count
        return view
    }

    /// 设置卡片间距及四周留白，单位为 pt。
    func spacing(_ distance: CGFloat) -> Self {
        var view = self
        view.spacing = distance
        return view
    }

    /// 设置视口上下两端的预加载距离，传 0 只保留与视口相交的卡片。
    func preloadDistance(_ distance: CGFloat) -> Self {
        var view = self
        view.preloadDistance = distance
        return view
    }

    /// 是否允许拖动排序，默认允许。关闭后仍可滚动和点击卡片中的控件。
    func canEdite(_ enabled: Bool) -> Self {
        var view = self
        view.reorder?.canEdite = enabled
        return view
    }

    /// 允许排序时，true 直接拖动，false 长按拖动。未指定时沿用 iOS 的编辑环境。
    func isEditing(_ active: Bool) -> Self {
        var view = self
        view.reorder?.isEditing = active
        return view
    }
}
