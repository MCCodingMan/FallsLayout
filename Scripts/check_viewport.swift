// 在 macOS 临时编译运行，AppKit 只用于离屏承载 SwiftUI 和模拟滚动。
// xcrun swiftc -parse-as-library Sources/FallsLayout/*.swift Scripts/check_viewport.swift -o /tmp/check_viewport && /tmp/check_viewport
import AppKit
import SwiftUI

private struct Row: Identifiable {
    let id: Int
    var height: CGFloat = 160
    var title = ""
}

private struct Sample: Equatable {
    let id: Int
    let token: UUID
    let title: String
    let x: CGFloat
    let y: CGFloat
    let width: CGFloat
}

private struct Samples: PreferenceKey {
    static let defaultValue: [Sample] = []
    static func reduce(value: inout [Sample], nextValue: () -> [Sample]) {
        value += nextValue()
    }
}

@MainActor
private final class CardHeight: ObservableObject {
    @Published var extra: CGFloat = 0
}

private struct Card: View {
    @ObservedObject var height: CardHeight
    let row: Row
    let title: String
    @State private var token = UUID()

    var body: some View {
        Color.blue.frame(height: row.height + (row.id == 0 ? height.extra : 0))
            .overlay { Text(title) }
            .background {
                GeometryReader { geometry in
                    let frame = geometry.frame(in: .global)
                    Color.clear.preference(key: Samples.self, value: [
                        Sample(id: row.id, token: token, title: title, x: frame.minX, y: frame.minY, width: frame.width)
                    ])
                }
            }
    }
}

@MainActor
private final class Fixture: ObservableObject {
    let height = CardHeight()
    @Published var rows = (0..<10_000).map { Row(id: $0) }
    @Published var columns = 1
    @Published var canEdite = true
    @Published var isEditing = false
    @Published var preload: CGFloat = 0
    @Published var spacing: CGFloat = 12
    @Published var suffix = ""
    var samples: [Int: Sample] = [:]
}

private struct TestView: View {
    @ObservedObject var fixture: Fixture
    let reorderable: Bool

    var body: some View {
        let suffix = fixture.suffix
        let card = { (row: Row) in Card(height: fixture.height, row: row, title: row.title + suffix) }
        let falls = reorderable
            ? LazyFallsView(reorderable: $fixture.rows, content: card)
            : LazyFallsView(fixture.rows, content: card)
        falls
            .columns(fixture.columns)
            .spacing(fixture.spacing)
            .canEdite(fixture.canEdite)
            .isEditing(fixture.isEditing)
            .preloadDistance(fixture.preload)
            .frame(width: 390, height: 800)
            .onPreferenceChange(Samples.self) { samples in
                fixture.samples = Dictionary(uniqueKeysWithValues: samples.map { ($0.id, $0) })
            }
    }
}

@main
@MainActor
private enum CheckViewport {
    static func main() {
        _ = NSApplication.shared
        check(columns: 1, reorderable: true) { fixture, _, wait in
            wait("单列初始位置") { fixture.samples[1]?.y == 184 }
            let token = fixture.samples[0]!.token
            fixture.columns = 3
            fixture.spacing = 9
            fixture.canEdite = false
            fixture.isEditing = true
            wait("动态切换三列和间距") {
                fixture.samples[0]?.width == 118 && fixture.samples[2]?.x == 263 &&
                fixture.samples[3]?.y == 178 && fixture.samples.count == 15
            }
            fixture.preload = 100
            wait("动态增加预加载") { Set(fixture.samples.keys) == Set(0..<18) }
            fixture.columns = 0
            fixture.spacing = -1
            fixture.preload = .infinity
            fixture.canEdite = true
            fixture.isEditing = false
            wait("无效配置按一列、零间距和零预加载处理") {
                fixture.samples[0]?.width == 390 && fixture.samples[1]?.y == 160 &&
                Set(fixture.samples.keys) == Set(0...5)
            }
            precondition(fixture.samples[0]?.token == token, "动态修改配置后首项状态丢失")
            print("PASS 链式配置动态更新、输入规范化和卡片状态保留")
        }
        check(columns: 1) { fixture, scroll, wait in
            // 第 7 项底部正好是 1376pt。向下 1pt 后，保留项在可见数组中的序号改变。
            scroll(1376)
            wait("第 7 项接触上边界") { Set(fixture.samples.keys) == Set(7...12) }
            let visible = 8...12
            let tokens = visible.map { fixture.samples[$0]!.token }
            scroll(1377)
            wait("第 7 项移出") { Set(fixture.samples.keys) == Set(visible) }
            precondition(visible.map { fixture.samples[$0]!.token } == tokens, "移出首项后相邻卡片状态丢失")
            scroll(1376)
            wait("第 7 项再次进入") { Set(fixture.samples.keys) == Set(7...12) }
            precondition(visible.map { fixture.samples[$0]!.token } == tokens, "恢复首项后相邻卡片状态丢失")
            fixture.rows.removeAll()
            wait("空数据") { fixture.samples.isEmpty }
            fixture.rows = [Row(id: 42)]
            wait("恢复单项") { fixture.samples.count == 1 && fixture.samples[42]?.y == 12 }
            print("PASS 可见下标变化、相邻卡片状态保留和空数据恢复")
        }
        check(columns: 1) { fixture, _, wait in
            wait("首屏相邻卡片") { fixture.samples[1] != nil }
            let original = fixture.samples[0]!.token
            let neighbor = fixture.samples[1]!.token
            fixture.rows[0] = Row(id: 10_000)
            wait("原下标换 ID") { fixture.samples[0] == nil && fixture.samples[10_000] != nil }
            precondition(fixture.samples[10_000]!.token != original, "新 ID 沿用了旧卡片状态")
            precondition(fixture.samples[1]?.token == neighbor, "更换首项后相邻卡片状态丢失")
            print("PASS 同下标更换业务 ID 重置状态，相邻卡片保留状态")
        }
        check(columns: 1) { fixture, _, wait in
            wait("首屏三张卡片") { fixture.samples[2] != nil }
            let previous = Set([fixture.samples[0]!.token, fixture.samples[1]!.token])
            let neighbor = fixture.samples[2]!.token
            fixture.rows.swapAt(0, 1)
            wait("可见卡片交换下标") { fixture.samples[1]?.y == 12 && fixture.samples[0]?.y == 184 }
            precondition(!previous.contains(fixture.samples[0]!.token) && !previous.contains(fixture.samples[1]!.token),
                         "交换下标后沿用了原卡片状态")
            precondition(fixture.samples[2]?.token == neighbor, "交换下标后未移动的卡片丢失状态")
            print("PASS 可见卡片互换下标重置状态，未移动项保留状态")
        }
        check(columns: 1, reorderable: true) { fixture, _, wait in
            wait("可排序首屏") { fixture.samples[1]?.y == 184 }
            let first = fixture.samples[0]!.token
            let second = fixture.samples[1]!.token
            fixture.rows.swapAt(0, 1)
            wait("等高交换") { fixture.samples[1]?.y == 12 && fixture.samples[0]?.y == 184 }
            fixture.rows[0].title = "变更"
            fixture.rows[0].height = 280
            wait("排序后内容和高度更新") {
                fixture.samples[1]?.title == "变更" && fixture.samples[0]?.y == 304
            }
            fixture.rows.swapAt(0, 1)
            wait("不同高度交换") { fixture.samples[0]?.y == 12 && fixture.samples[1]?.y == 184 }
            precondition(fixture.samples[0]?.token == first && fixture.samples[1]?.token == second)
            fixture.rows.removeFirst()
            wait("删除后补位") { fixture.samples[0] == nil && fixture.samples[1]?.y == 12 }
            precondition(fixture.samples[1]?.token == second)
            print("PASS 排序模式等高和不同高度交换、同 ID 更新、删除后保留卡片状态")
        }
        check(columns: 1) { fixture, _, wait in
            wait("首项初始高度") { fixture.samples[1]?.y == 184 }
            let token = fixture.samples[0]!.token
            fixture.rows[0].title = "同 ID 更新"
            wait("仅更新标题") { fixture.samples[0]?.title == "同 ID 更新" && fixture.samples[1]?.y == 184 }
            precondition(fixture.samples[0]?.token == token, "等高内容变化后状态丢失")
            fixture.suffix = "！"
            wait("仅更新闭包捕获值") { fixture.samples[0]?.title == "同 ID 更新！" }
            precondition(fixture.samples[0]?.token == token, "闭包捕获值变化后状态丢失")
            fixture.rows[0] = Row(id: 0, height: 350, title: "替换内容")
            wait("同 ID 替换并重新测高") {
                fixture.samples[0]?.title == "替换内容！" && fixture.samples[1]?.y == 374
            }
            precondition(fixture.samples[0]?.token == token, "同 ID 替换后状态丢失")
            print("PASS 同 ID 等高更新、闭包捕获值变化、增高重排均刷新内容并保留状态")
        }
        check(columns: 1) { fixture, scroll, wait in
            wait("初始末项") { fixture.samples[4]?.y == 700 }
            fixture.rows[4].height = 300
            // 下一项起点应为 1012，旧高度对应的错误起点为 872。
            scroll(110)
            wait("增高后滚动查询") { fixture.samples[4]?.y == 590 && fixture.samples[5] == nil }
            fixture.rows[4].height = 198
            wait("缩短后恰好接触下边界") { fixture.samples[5]?.y == 800 }
            fixture.rows[4].height = 199
            wait("超出下边界") { fixture.samples[5] == nil }
            print("PASS 单列末项测高后滚动、边界载入和移除")
        }
        if #available(macOS 15.0, *) {
            check(columns: 1) { fixture, scroll, wait in
                fixture.preload = 250
                wait("首屏预加载") { fixture.samples[5] != nil }
                scroll(8_640)
                wait("滚动到第 50 项") { fixture.samples[50] != nil && fixture.samples[49] != nil }
                let top = fixture.samples[50]!
                let previous = fixture.samples[49]!
                fixture.rows[49].height = 260
                wait("增高上方预加载项时保留锚点") {
                    fixture.samples[49]?.y == previous.y - 100 && fixture.samples[50]?.y == top.y
                }
                fixture.rows[49].height = 160
                wait("还原预加载项时保留锚点") {
                    fixture.samples[49]?.y == previous.y && fixture.samples[50]?.y == top.y
                }
                precondition(fixture.samples[50]?.token == top.token)
                print("PASS 上方预加载项高度增减时保留锚点和卡片状态")
            }
        }
        check(columns: 1) { fixture, _, wait in
            wait("初始位置") { fixture.samples[1]?.y == 184 }
            let first = fixture.samples[0]?.token
            fixture.height.extra = 190
            wait("卡片内部增高") { fixture.samples[1]?.y == 374 && fixture.samples.count == 4 }
            fixture.height.extra = 0
            wait("卡片内部还原") { fixture.samples[1]?.y == 184 && fixture.samples.count == 5 }
            precondition(fixture.samples[0]?.token == first, "内部高度变化后状态丢失")
            print("PASS 仅卡片观察对象变化时重新测高与状态保留")
        }
        check(columns: 2) { fixture, scroll, wait in
            wait("双列初始位置") {
                fixture.samples[0]?.x == 12 && fixture.samples[1]?.x == 201 && fixture.samples[2]?.y == 184
            }
            scroll(8_600)
            // 视口 8600...9400，行距 172，两列的行起点为 12 + 172 * 行号。
            for (distance, expected) in [(0, 98..<110), (100, 98..<112), (2000, 76..<134), (0, 98..<110)] {
                fixture.preload = CGFloat(distance)
                wait("预加载 \(distance)pt") { Set(fixture.samples.keys) == Set(expected) }
            }
            print("PASS 预加载 0 / 100 / 2000pt")
        }
        check(columns: 2) { fixture, scroll, wait in
            // 左列长卡片一直可见，右列滚动一行后，可见下标集合仍有缺口。
            fixture.rows[0].height = 2_000
            wait("长卡片推动后续项至右列") { fixture.samples[2]?.x == 201 && fixture.samples[3]?.y == 356 }
            scroll(700)
            wait("双列不连续下标") { Set(fixture.samples.keys) == [0, 5, 6, 7, 8, 9] }
            let retained = [0, 6, 7, 8, 9]
            let tokens = retained.map { fixture.samples[$0]!.token }
            scroll(872)
            wait("右列移出一项并进入一项") { Set(fixture.samples.keys) == [0, 6, 7, 8, 9, 10] }
            precondition(retained.map { fixture.samples[$0]!.token } == tokens, "双列重叠卡片状态丢失")
            print("PASS 双列不连续下标只挂载相交项，重叠卡片保留状态")
        }
        check(columns: 2) { fixture, _, wait in
            let first = fixture.samples[0]?.token
            fixture.rows[0].height = 350
            wait("双列回填后重排") {
                fixture.samples[2]?.x == 201 && fixture.samples[2]?.y == 184 && fixture.samples[3]?.y == 356
            }
            fixture.spacing = 10
            wait("新列宽重新测高") {
                fixture.samples[0]?.width == 180 && fixture.samples[4]?.y == 370
            }
            fixture.rows[0].height = 160
            wait("还原首项") { fixture.samples[2]?.x == 10 && fixture.samples[2]?.y == 180 }
            precondition(fixture.samples[0]?.token == first, "同 ID 重排后状态丢失")
            print("PASS 双列重排、列宽变化、同 ID 高度恢复与状态保留")
        }
        check(columns: 1) { fixture, scroll, wait in
            fixture.rows[0].height = 350
            wait("首次测高") { fixture.samples[1]?.y == 374 && fixture.samples.count == 4 }
            let row = fixture.rows.removeFirst()
            wait("移除首项") { fixture.samples[0] == nil && fixture.samples[1]?.y == 12 }
            fixture.rows.insert(row, at: 0)
            wait("重新插入相同 ID") { fixture.samples[1]?.y == 374 && fixture.samples.count == 4 }
            let beforeScroll = fixture.samples[0]!.token
            scroll(8_600)
            wait("滚出首屏") { fixture.samples[0] == nil && !fixture.samples.isEmpty }
            scroll(0)
            wait("回滚后高度") { fixture.samples[1]?.y == 374 && fixture.samples.count == 4 }
            precondition(fixture.samples[0]!.token != beforeScroll, "离开保留范围后仍沿用旧状态")
            print("PASS 删除、重新插入同 ID 和回滚后状态重建与测高")
        }
        check(columns: 1) { fixture, scroll, wait in
            scroll(1_719_200)
            let ids = 9995..<10_000
            wait("滚动至底部") { ids.allSatisfy { fixture.samples[$0] != nil } }
            let before = ids.map { fixture.samples[$0]!.token }
            fixture.rows.append(contentsOf: (10_000..<10_020).map { Row(id: $0) })
            scroll(1_719_300)
            wait("新卡片进入视口") { fixture.samples[10_000] != nil }
            precondition(ids.compactMap { fixture.samples[$0]?.token } == before, "追加后可见卡片状态丢失")
            print("PASS 追加 20 项后原有的 5 张可见卡片保留 @State")
        }
    }

    private static func check(columns: Int, reorderable: Bool = false, run: (Fixture, (CGFloat) -> Void, (String, () -> Bool) -> Void) -> Void) {
        let fixture = Fixture()
        fixture.columns = columns
        let host = NSHostingView(rootView: TestView(fixture: fixture, reorderable: reorderable))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 390, height: 800),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        defer { window.close() }

        func wait(_ message: String, until condition: () -> Bool) {
            let end = Date(timeIntervalSinceNow: 3)
            while !condition() && Date() < end {
                host.layoutSubtreeIfNeeded()
                window.displayIfNeeded()
                RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01))
            }
            precondition(condition(), "\(message) 超时，当前卡片 \(fixture.samples.keys.sorted())")
        }
        func findScrollView(in view: NSView) -> NSScrollView? {
            if let scroll = view as? NSScrollView { return scroll }
            for child in view.subviews {
                if let scroll = findScrollView(in: child) { return scroll }
            }
            return nil
        }
        wait("首屏加载") { fixture.samples[0] != nil }
        guard let scroll = findScrollView(in: host) else { preconditionFailure("未找到滚动容器") }
        run(fixture, { y in
            scroll.contentView.scroll(to: NSPoint(x: 0, y: y))
            scroll.reflectScrolledClipView(scroll.contentView)
        }, wait)
    }
}
