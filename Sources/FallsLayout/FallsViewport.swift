import SwiftUI

/// 业务数据只在主线程与位置结果关联；构造此包装不执行全量位置计算。
struct FallsSnapshot<Item: Identifiable> {
    let items: [Item]
    let positions: FallsPositions
    var revision: UUID { positions.revision }
    var frames: FallsFrames { positions.frames }
    var size: CGSize { positions.size }
    func indices(in range: ClosedRange<CGFloat>) -> [Int] {
        // 异步计算尚未追上数据删除时，旧位置中超出新数据长度的索引不能进入视图树。
        positions.indices(in: range).filter { items.indices.contains($0) }
    }
}

/// 普通模式使用下标和业务 ID。排序时只按业务 ID 移动原卡片。
private struct FallsCardID<ID: Hashable>: Hashable {
    let index: Int?
    let itemID: ID
}

private struct FallsCard<ID: Hashable>: Identifiable {
    let index: Int
    let id: FallsCardID<ID>
}

/// 管理视口和可选的拖动手势；快照由父视图传入，普通滚动不重建全量位置。
@available(iOS 16.0, macOS 13.0, *)
struct FallsViewport<Item: Identifiable, Content: View>: View {
    let published: FallsSnapshot<Item>
    let reorder: FallsReorderHandler<Item.ID>?
    private var drag: FallsDrag<Item.ID>? { tracking.drag }
    @State private var preview: FallsPreview?
    @State private var landingID: Item.ID?
    @State private var translation: CGSize = .zero
    @State private var edgeDirection = 0

    // 业务数据和对应位置一起发布后才撤销投影。等高换位时 revision 可能不变。
    private var landed: Bool {
        guard let landingID, let preview else { return false }
        return !published.items.indices.contains(preview.source) || published.items[preview.source].id != landingID
    }

    private var markerOffset: CGFloat {
        if #available(iOS 18.0, macOS 15.0, *) { return 0 }
        return correctionOffset
    }

    #if os(iOS)
    @Environment(\.editMode) private var editMode
    #endif
    @GestureState private var touchStart: CGPoint?
    @State private var lifted: Int?
    private let liftHeight: CGFloat = 4
    let cache: FallsPositionCache
    // 末项测高可能无需发布 UI 更新。滚动查询和下一次摆放始终读最新已提交位置。
    private var snapshot: FallsSnapshot<Item> {
        if reorder != nil { return published }
        return FallsSnapshot(items: published.items, positions: cache.positions ?? published.positions)
    }
    let viewportHeight: CGFloat
    let preloadDistance: CGFloat
    let content: (Item) -> Content
    let onMeasure: @MainActor @Sendable ([(Int, CGSize)], CGFloat) -> Void
    /// 测量回填前保存一个可见元素及它距屏幕顶部的距离，用于回填后补偿偏移。
    let tracking: FallsScrollTracking<Item.ID>
    /// 只有查询结果改变才写入此状态；原始偏移变化不会直接重建卡片树。
    @State private var visibleIndices: [Int]?
    @State private var correctionOffset: CGFloat = 0
    @Namespace private var correctionMarker
    /// 每个实例独立命名，避免同一页面多个瀑布流相互读取坐标。
    @Namespace private var coordinateSpace

    var body: some View {
        let projection = landed ? nil : preview
        let scroll = ScrollView {
            FallsVisibleContent(indices: $visibleIndices) { visible in
                let current = snapshot
                // 首次显示按当前偏移查询；数据缩短时过滤异步回填前的旧下标。
                var indices = (landed ? nil : visible) ?? queriedIndices(at: tracking.offset)
                if let lifted, !indices.contains(lifted) { indices.append(lifted) }
                let cards = indices.compactMap { index -> FallsCard<Item.ID>? in
                    guard current.items.indices.contains(index), current.frames.indices.contains(index) else { return nil }
                    let id = FallsCardID(index: reorder == nil ? index : nil, itemID: current.items[index].id)
                    return FallsCard(index: index, id: id)
                }
                return FallsLayout(positions: current.positions, correctionOffset: markerOffset,
                                   preview: projection, lifted: lifted, onMeasure: onMeasure) {
                    ForEach(cards) { card in
                        let view = content(current.items[card.index])
                            .frame(width: current.positions.columnWidth, alignment: .leading)
                            .fixedSize(horizontal: false, vertical: true)
                            .layoutValue(key: FallsIndexKey.self, value: card.index)
                        if reorder != nil {
                            let active = card.index == lifted
                            // 卡片跟手后，松手点仍可能落在卡片内按钮的命中范围。
                            view.disabled(active)
                                .scaleEffect(active ? 1.06 : 1)
                                .shadow(color: .black.opacity(active ? 0.24 : 0), radius: 8, y: 6)
                                .offset(y: active ? -liftHeight : 0)
                                .modifier(FallsTranslation(delta: active ? $translation : .constant(.zero)))
                                .zIndex(active ? 1 : 0)
                                .transition(.asymmetric(insertion: .identity,
                                                        removal: .scale(scale: 0.1).combined(with: .opacity)))
                        } else {
                            view
                        }
                    }
                    if #unavailable(iOS 18.0, macOS 15.0) {
                        Color.clear.frame(width: 1, height: 1)
                            .id(correctionMarker)
                            .allowsHitTesting(false)
                    }
                }
            }
            .background {
                // 内容原点相对滚动容器的位移给出偏移量，不在布局回调中修改状态。
                if #available(iOS 18.0, macOS 15.0, *) {
                    // 新系统只监听原生滚动几何，避免同时运行不使用的 Preference 路径。
                    EmptyView()
                } else {
                    GeometryReader { geometry in
                        Color.clear.preference(
                            key: FallsOffsetKey.self,
                            value: -geometry.frame(in: .named(coordinateSpace)).minY
                        )
                    }
                }
            }
        }
        .coordinateSpace(name: coordinateSpace)
        .modifier(FallsScrollObserver(onOffsetChange: updateVisibleIndices))
        .task(id: published.revision) {
            // 用新快照恢复锚点并查询可见范围，避免读取回填前的 frame。
            if let anchor = tracking.pendingAnchor {
                tracking.pendingAnchor = nil
                // 普通回填和尾部追加直接验证原下标，仅当元素移动时才按 ID 查找。
                let items = snapshot.items
                let index = items.indices.contains(anchor.index) && items[anchor.index].id == anchor.id
                    ? anchor.index : items.firstIndex { $0.id == anchor.id }
                if let index, snapshot.frames.indices.contains(index) {
                    let target = min(max(0, snapshot.frames[index].minY - anchor.screenY),
                                     max(0, snapshot.size.height - viewportHeight))
                    if abs(target - tracking.offset) > 0.5 { correctionOffset = target }
                }
            }
            // 回填会改变可见项的位置，即使偏移没有变化也需要刷新显示集合。
            updateVisibleIndices(tracking.offset)
        }
        // 丢弃旧范围，让 body 按最新参数查询，兼容单参数 onChange 捕获旧视图的系统。
        .onChange(of: viewportHeight) { _ in visibleIndices = nil }
        .onChange(of: preloadDistance) { _ in visibleIndices = nil }

        if let reorder {
            corrected(scroll)
                .scrollDisabled(lifted != nil)
                .onChange(of: landed) { done in
                    guard done else { return }
                    landingID = nil
                    preview = nil
                    visibleIndices = snapshot.indices(in: retainedRange(at: tracking.offset))
                }
                .simultaneousGesture(reorder.canEdite ? reorderGesture : nil)
                .onChange(of: reorder.canEdite) { enabled in
                    if !enabled { finish(commit: false) }
                }
                .onChange(of: touchStart) { start in
                    if start == nil, drag != nil { finish(commit: false) }
                }
                .onDisappear { if drag != nil { finish(commit: false) } }
                .task(id: edgeDirection) {
                    await scrollAtEdge()
                }
        } else {
            corrected(scroll)
        }
    }

    @ViewBuilder private func corrected<V: View>(_ scroll: V) -> some View {
        if #available(iOS 18.0, macOS 15.0, *) {
            scroll.modifier(FallsScrollCorrection(offset: $correctionOffset))
        } else {
            ScrollViewReader { reader in
                scroll.onChange(of: correctionOffset) { _ in reader.scrollTo(correctionMarker, anchor: .top) }
            }
        }
    }

    /// 每次偏移回调仅查询布局缓存，不修改测量缓存，也不重新计算全部位置。
    private func queriedIndices(at offset: CGFloat) -> [Int] {
        let range = retainedRange(at: offset)
        if !landed, let preview { return preview.indices(in: range) }
        return snapshot.indices(in: range)
    }

    private func retainedRange(at offset: CGFloat) -> ClosedRange<CGFloat> {
        // 上下各保留调用方指定的距离，快速滚动时也遵守零预加载。
        let top = offset - preloadDistance
        let bottom = offset + max(0, viewportHeight) + preloadDistance
        return top...bottom
    }

    /// 将高频滚动事件压缩为真正的显示集合变化；保留最新偏移供测量回填恢复锚点。
    private func updateVisibleIndices(_ offset: CGFloat) {
        guard offset.isFinite else { return }
        // 后台计算期间用户仍可滚动，补偿锚点要跟随实际位移，不能把用户拉回旧偏移。
        if let anchor = tracking.pendingAnchor {
            tracking.pendingAnchor = FallsScrollAnchor(
                id: anchor.id,
                index: anchor.index,
                screenY: anchor.screenY - (offset - tracking.offset)
            )
        }
        let moved = tracking.offset != offset
        tracking.offset = offset
        if let drag, let window = tracking.window, moved || window.revision != published.revision {
            updateDrag(drag)
        }
        let next = queriedIndices(at: offset)
        guard visibleIndices != next else { return }
        visibleIndices = next
    }
}

private extension FallsViewport {
    var isEditing: Bool {
        if let explicit = reorder?.isEditing { return explicit }
        #if os(iOS)
        return editMode?.wrappedValue.isEditing == true
        #else
        return false
        #endif
    }

    var reorderGesture: some Gesture {
        // 长按手势本身没有坐标。记录按下位置，长按成功时无需等待手指移动。
        let hold = LongPressGesture(minimumDuration: 0.3).onEnded { _ in
            if let touchStart { lift(at: touchStart) }
        }
        return DragGesture(minimumDistance: isEditing ? 4 : 0, coordinateSpace: .named(coordinateSpace))
            .updating($touchStart) { point, start, _ in
                if start == nil { start = point.startLocation }
            }
            .onChanged { point in
                if drag == nil, isEditing { lift(at: point.startLocation) }
                guard var drag else { return }
                drag.location = point.location
                updateDrag(drag)
            }
            .onEnded { point in
                if var drag, point.location != drag.location {
                    drag.location = point.location
                    updateDrag(drag)
                }
                finish(commit: true)
            }
            .simultaneously(with: isEditing ? nil : hold)
    }

    func lift(at start: CGPoint) {
        guard landingID == nil, drag == nil else { return }
        let y = start.y + tracking.offset
        let current = snapshot
        guard let index = current.indices(in: y...y).first(where: {
            current.frames[$0].contains(CGPoint(x: start.x, y: y))
        }) else { return }
        let frame = current.frames[index].offsetBy(dx: 0, dy: -tracking.offset)
        tracking.drag = FallsDrag(id: current.items[index].id, source: index, destination: index,
                                  origin: frame, start: start, location: start)
        withAnimation(fallsReorderAnimation) { lifted = index }
    }

    func updateDrag(_ value: FallsDrag<Item.ID>) {
        let current = snapshot
        let offset = tracking.offset
        guard current.items.indices.contains(value.source), current.items[value.source].id == value.id else {
            finish(commit: false)
            return
        }
        let frame = value.frame(at: offset)
        let origin = current.frames[value.source].origin
        translation = CGSize(width: frame.minX - origin.x, height: frame.minY - origin.y)
        let speed = value.speed(in: viewportHeight)
        let direction = speed == 0 ? 0 : (speed > 0 ? 1 : -1)
        if edgeDirection != direction { edgeDirection = direction }

        let range = retainedRange(at: offset)
        let window: FallsDropWindow
        let refresh: Bool
        if let cached = tracking.window, cached.revision == current.revision,
           cached.range.lowerBound <= range.lowerBound, cached.range.upperBound >= range.upperBound {
            window = cached
            refresh = false
        } else {
            // 多保留半屏数值位置供滚动复用，不扩大实际挂载范围。
            let padding = viewportHeight / 2
            window = FallsDropWindow(positions: current.positions, source: value.source,
                                     range: (range.lowerBound - padding)...(range.upperBound + padding),
                                     previous: tracking.window)
            tracking.window = window
            refresh = true
        }
        let index = window.insertionIndex(near: CGPoint(x: frame.midX, y: frame.midY - liftHeight),
                                          viewport: offset...(offset + viewportHeight))
        var next = value
        if index != value.destination { next.destination = index }
        tracking.drag = next
        guard refresh || index != value.destination else { return }
        let result = window.project(index, in: current.positions)
        let indices = result.indices(in: range)
        let apply = {
            preview = result
            if visibleIndices != indices { visibleIndices = indices }
        }
        if index != value.destination {
            withAnimation(fallsReorderAnimation, apply)
        } else {
            apply()
        }
    }

    func finish(commit: Bool) {
        guard let drag else { return }
        tracking.drag = nil
        tracking.window = nil
        edgeDirection = 0
        withAnimation(fallsReorderAnimation) {
            lifted = nil
            if commit, drag.source != drag.destination, let reorder, reorder.canEdite {
                landingID = drag.id
                reorder.commit(FallsMove(id: drag.id, source: drag.source, destination: drag.destination))
            } else {
                preview = nil
                visibleIndices = snapshot.indices(in: retainedRange(at: tracking.offset))
            }
            translation = .zero
        }
    }

    func scrollAtEdge() async {
        var last = ProcessInfo.processInfo.systemUptime
        while let drag, drag.speed(in: viewportHeight) != 0 {
            do { try await Task.sleep(for: .milliseconds(16)) }
            catch { return }
            guard let current = self.drag else { return }
            let now = ProcessInfo.processInfo.systemUptime
            let step = current.speed(in: viewportHeight) * min(now - last, 1.0 / 30)
            last = now
            let limit = max(0, (preview?.height ?? snapshot.size.height) - viewportHeight)
            let target = min(max(0, tracking.offset + step), limit)
            if target != tracking.offset { correctionOffset = target }
        }
    }
}

/// 只有提起的卡片订阅触点变化，移动手指不触发整个 ForEach 更新。
private struct FallsTranslation: ViewModifier {
    @Binding var delta: CGSize

    func body(content: Content) -> some View { content.offset(delta) }
}

/// 在布局内容中读取下标，让滚动容器和偏移监听不依赖每次可见集合变化。
private struct FallsVisibleContent<Content: View>: View {
    @Binding var indices: [Int]?
    let content: ([Int]?) -> Content

    var body: some View { content(indices) }
}

/// 新系统按锚点目标直接修正偏移，不需要额外的定位标记。
@available(iOS 18.0, macOS 15.0, *)
private struct FallsScrollCorrection: ViewModifier {
    @Binding var offset: CGFloat
    @State private var position = ScrollPosition()

    func body(content: Content) -> some View {
        content.scrollPosition($position)
            .onChange(of: offset) { _, target in position.scrollTo(y: target) }
    }
}

/// 优先使用系统提供的真实滚动几何；旧系统才监听内容原点 Preference。
@available(iOS 16.0, macOS 13.0, *)
private struct FallsScrollObserver: ViewModifier {
    /// 回调接收原始偏移，是否更新视图由显示集合比较决定，不再直接写入 Binding。
    let onOffsetChange: (CGFloat) -> Void

    @ViewBuilder func body(content: Content) -> some View {
        if #available(iOS 18.0, macOS 15.0, *) {
            content.onScrollGeometryChange(for: CGFloat.self) { geometry in
                // contentOffset 包含顶部安全区偏移，归一化后内容顶部对应零。
                geometry.contentOffset.y + geometry.contentInsets.top
            } action: { _, value in
                onOffsetChange(value)
            }
        } else {
            // iOS 16/17 没有公开的 ScrollGeometry，继续通过命名坐标空间观察原点。
            content.onPreferenceChange(FallsOffsetKey.self) { onOffsetChange($0) }
        }
    }
}

/// 高频跟踪数据不发布 objectWillChange；只有显示集合或实际布局改变才驱动 SwiftUI。
/// StateObject 仅负责生命周期，不以每一像素的滚动作为视图刷新信号。
/// 此处只保存 ID，不执行哈希运算，避免将不必要的协议一致性跨入主执行器。
@MainActor
final class FallsScrollTracking<ID>: ObservableObject {
    var drag: FallsDrag<ID>?
    var window: FallsDropWindow?
    var renderedTail: FallsRenderedTail?
    var offset: CGFloat = 0
    var pendingAnchor: FallsScrollAnchor<ID>?

    func canReusePlacement(for result: FallsPositions) -> Bool {
        defer { renderedTail = nil }
        guard let tail = renderedTail, pendingAnchor == nil, offset == tail.offset,
              result.columns == 1, result.recalculatedFrom == tail.index,
              result.frames.indices.contains(tail.index),
              result.frames[tail.index].height == tail.height,
              abs(result.size.height - tail.extent) < 0.000001 else { return false }
        // 前缀未变。末项缩短后，下一项恰好碰到预加载下边界也要刷新。
        let next = tail.index + 1
        return next == result.frames.count || result.frames[next].minY > tail.bottom
    }
}

/// 单列本次摆放的末项及滚动范围，只保留到下一次位置提交。
struct FallsRenderedTail {
    let index: Int
    let height: CGFloat
    let extent: CGFloat
    let offset: CGFloat
    let bottom: CGFloat
}

/// 只记录稳定 ID 和屏幕相对位置，不保留卡片 View 或依赖 UIKit 滚动对象。
struct FallsScrollAnchor<ID> {
    let id: ID
    /// 记录当前数据下标，常规测量回填可直接定位，避免每次扫描整个数据源。
    let index: Int
    let screenY: CGFloat
}

/// 使用不可变默认值，避免 Swift 6 下共享可变静态状态的并发诊断。
private struct FallsOffsetKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        // 单个瀑布流只有一个几何标记，直接采用该标记最新的偏移量。
        value = nextValue()
    }
}
