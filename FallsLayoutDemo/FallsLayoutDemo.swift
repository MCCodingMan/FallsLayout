import SwiftUI
import FallsLayout

struct DemoItem: Identifiable, Equatable {
    let id: Int
    let color: Color
    let height: CGFloat

    // 每次启动只生成一次，离屏后重新出现时保持原有高度。
    static let samples: [DemoItem] = {
        let colors: [Color] = [.teal, .orange, .indigo, .pink, .mint, .blue, .yellow, .purple, .cyan]
        return (0..<10_000).map { index in
            DemoItem(id: index, color: colors[index % colors.count], height: .random(in: 50...100))
        }
    }()
}

/// 测试入口使用原生导航容器，为内容留下正确的安全区和滚动视口。
@main
struct FallsLayoutDemoApp: App {
    var body: some Scene {
        WindowGroup { ContentView() }
    }
}

private struct Block: View {
    let item: DemoItem
    let isEditing: Bool
    let delete: () -> Void

    var body: some View {
        RoundedRectangle(cornerRadius: 12, style: .continuous)
            .fill(item.color)
            .frame(height: item.height)
            .overlay { Text("\(item.id)") }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("色块 \(item.id + 1)")
            .overlay(alignment: .topTrailing) {
                if isEditing {
                    Button(action: delete) {
                        Image(systemName: "xmark.circle.fill")
                            .symbolRenderingMode(.palette)
                            .foregroundStyle(.white, .black.opacity(0.55))
                            .font(.system(size: 17, weight: .semibold))
                            .frame(width: 28, height: 28)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("删除色块 \(item.id + 1)")
                }
            }
    }
}

/// 每张已挂载的色块只上报一个锚点，不依赖布局库的预估位置。
private struct CardBounds: PreferenceKey {
    static let defaultValue: [Anchor<CGRect>] = []

    static func reduce(value: inout [Anchor<CGRect>], nextValue: () -> [Anchor<CGRect>]) {
        value.append(contentsOf: nextValue())
    }
}

private struct CardCounts: Equatable {
    var visible = 0
    var preloaded = 0
    var mounted = 0
}

private struct StatisticsRow: View {
    // 只让统计行读取计数变化，避免滚动时重新构造瀑布流。
    @Binding var counts: CardCounts

    var body: some View {
        HStack(spacing: 0) {
            metric("当前可见", counts.visible)
            metric("预加载", counts.preloaded)
            metric("实际挂载", counts.mounted)
        }
    }

    private func metric(_ title: String, _ value: Int) -> some View {
        VStack(spacing: 2) {
            Text("\(value)").font(.title3.weight(.semibold))
            Text(title).font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue("\(value)")
    }
}

struct ContentView: View {
    @State private var items = DemoItem.samples
    @State private var columns = 5
    @State private var spacing: CGFloat = 8
    @State private var preloadDistance: CGFloat = 100
    @State private var isEditing = false
    @State private var showsSettings = false
    @State private var counts = CardCounts()

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if showsSettings {
                    settings
                    Divider()
                }

                LazyFallsView(reorderable: $items) { item in
                    Block(item: item, isEditing: isEditing) {
                        items.removeAll { $0.id == item.id }
                    }
                    .background {
                        if showsSettings {
                            Color.clear.anchorPreference(key: CardBounds.self, value: .bounds) { [$0] }
                        }
                    }
                }
                .columns(columns)
                .spacing(spacing)
                .preloadDistance(preloadDistance)
                .isEditing(isEditing)
                .background(Color.secondary.opacity(0.08))
                .backgroundPreferenceValue(CardBounds.self) { anchors in
                    if showsSettings {
                        GeometryReader { viewport in
                            let current = statistics(for: anchors, in: viewport)
                            Color.clear
                                .onAppear { counts = current }
                                .onChange(of: current) { counts = $0 }
                        }
                    }
                }
            }
            .navigationTitle("瀑布流")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button(showsSettings ? "收起" : "设置") {
                        showsSettings.toggle()
                    }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button(isEditing ? "完成" : "编辑") {
                        isEditing.toggle()
                    }
                }
            }
        }
    }

    private func statistics(for anchors: [Anchor<CGRect>], in viewport: GeometryProxy) -> CardCounts {
        let bounds = CGRect(origin: .zero, size: viewport.size)
        let retained = bounds.insetBy(dx: 0, dy: -preloadDistance)
        var result = CardCounts(mounted: anchors.count)
        for anchor in anchors {
            let frame = viewport[anchor]
            if bounds.intersects(frame) {
                result.visible += 1
            } else if retained.intersects(frame) {
                result.preloaded += 1
            }
        }
        return result
    }

    private var settings: some View {
        Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 10) {
            GridRow {
                Text("列数")
                Picker("列数", selection: $columns) {
                    ForEach(1...6, id: \.self) { count in
                        Text("\(count)").tag(count)
                    }
                }
                .pickerStyle(.segmented)
                .gridCellColumns(2)
            }
            GridRow {
                Text("卡片间距")
                Slider(value: $spacing, in: 0...20, step: 1) {
                    Text("卡片间距")
                }
                .accessibilityValue("\(Int(spacing)) pt")
                Text("\(Int(spacing)) pt")
                    .gridColumnAlignment(.trailing)
            }
            GridRow {
                Text("预加载距离")
                Slider(value: $preloadDistance, in: 0...2000, step: 50) {
                    Text("预加载距离")
                }
                .accessibilityValue("\(Int(preloadDistance)) pt")
                Text("\(Int(preloadDistance)) pt")
                    .frame(minWidth: 64, alignment: .trailing)
            }
            StatisticsRow(counts: $counts)
                .gridCellColumns(3)
        }
        .font(.subheadline)
        .monospacedDigit()
        .padding(.horizontal)
        .padding(.vertical, 12)
    }
}
