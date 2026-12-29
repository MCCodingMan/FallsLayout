# FallsLayout

[English](README.md) · **简体中文**

[![Swift 6.4](https://img.shields.io/badge/Swift-6.4-F05138?logo=swift&logoColor=white)](Package.swift)
[![iOS 16+](https://img.shields.io/badge/iOS-16%2B-222222?logo=apple)](Package.swift)
[![macOS 13+](https://img.shields.io/badge/macOS-13%2B-222222?logo=apple)](Package.swift)
[![Swift Package Manager](https://img.shields.io/badge/SwiftPM-compatible-27864A)](Package.swift)

适用于 iOS 和 macOS 的纯 SwiftUI 瀑布流。给 `LazyFallsView` 传入数据集合和卡片视图，它会按列宽测量卡片高度，依次填入当前最短的列，并处理纵向滚动。无需提供高度计算闭包，也不依赖第三方库。

| 拖动排序 | 边缘自动滚动 | 懒加载实时统计 |
| :---: | :---: | :---: |
| [![2 号卡片浮起，与 3 号卡片交换位置](Docs/Media/reorder.gif)](Docs/Media/FallsLayout.mp4) | [![拖住 17 号卡片靠近下边缘，瀑布流自动滚动](Docs/Media/edge-scroll.gif)](Docs/Media/FallsLayout.mp4) | [<img src="Docs/Media/settings.png" width="244" alt="设置面板显示当前可见、预加载和实际挂载的卡片数量">](Docs/Media/settings.png) |

**[观看完整演示视频 · MP4 · 约 29 秒](Docs/Media/FallsLayout.mp4)**  
00:00 长按浮起与拖动 · 00:11 编辑与删除 · 00:17 拖动时向下和向上自动滚动

[安装](#安装) · [快速开始](#快速开始) · [拖动排序](#拖动排序) · [配置项](#配置项) · [懒加载与状态复用](#懒加载与状态复用) · [运行示例](#运行示例)

## 功能

- **卡片高度自适应**　支持混排文本、图片和自定义 SwiftUI 视图。卡片显示后，高度仍可随内容变化。
- **懒加载**　可设置视口上下两侧的预加载距离。布局会缓存测量结果，从最早受影响的位置开始重排。
- **动态配置**　用 SwiftUI 状态实时调整列数、卡片间距和预加载距离。
- **拖动排序**　支持浮起、实时让位、落位动画和上下边缘自动滚动。排序成功后只向绑定集合写回一次。
- **随附 iOS Demo**　可用 10,000 张卡片体验排序、删除和实时统计。操作按钮和统计面板由 Demo 实现。

## 安装

[Package.swift](Package.swift) 要求 Swift 工具链 6.4 或更高版本，最低支持 iOS 16 和 macOS 13。库产品名和模块名均为 `FallsLayout`。

**使用 Xcode**　选择 **File → Add Package Dependencies…**，输入 `https://github.com/MCCodingMan/FallsLayout.git`。选择 **Up to Next Major Version**，起始版本填 `1.0.0`，将 `FallsLayout` 产品添加到应用的 Target。已有本地源码时，也可选择 **Add Local…**，选中包含 [Package.swift](Package.swift) 的根目录。

**使用 Swift Package Manager**　下面以名为 `Gallery` 的包为例，给出完整的 `Package.swift`。已有项目只需将包依赖和产品依赖分别加入对应的 `dependencies` 数组。

```swift
// swift-tools-version: 6.4
import PackageDescription

let package = Package(
    name: "Gallery",
    platforms: [.iOS(.v16), .macOS(.v13)],
    dependencies: [
        .package(url: "https://github.com/MCCodingMan/FallsLayout.git", from: "1.0.0")
    ],
    targets: [
        .target(
            name: "Gallery",
            dependencies: [.product(name: "FallsLayout", package: "FallsLayout")]
        )
    ]
)
```

## 快速开始

只展示内容时使用 `LazyFallsView(items)`。它内置了 `ScrollView`，请为它留出确定的可用高度，避免在外层再嵌套纵向滚动容器。

```swift
import SwiftUI
import FallsLayout

struct Note: Identifiable {
    let id: Int
    let text: String

    static let samples = [
        Note(id: 1, text: "买咖啡豆"),
        Note(id: 2, text: "沿着海岸步道散步，中午在灯塔旁边的餐厅吃饭。"),
        Note(id: 3, text: "订火车票"),
        Note(id: 4, text: "周五下午去冲印店取照片。")
    ]
}

struct NoteBoard: View {
    var body: some View {
        LazyFallsView(Note.samples) { note in
            Text(note.text)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding()
                .background(.teal.opacity(0.15), in: RoundedRectangle(cornerRadius: 12))
        }
        .columns(2)
        .spacing(12)
        .preloadDistance(150)
    }
}
```

文字会根据列宽自动换行。展示网络图片时，如果已知原图宽高，可按宽高比预留空间，减少加载完成后的重排。需要固定高度时，也可以直接给卡片添加 `.frame(height:)`。

## 拖动排序

把下面的视图放在同一文件的 `NoteBoard` 后面。`reorderable:` 接收集合的绑定，链式修饰符直接接收状态值。滑块和开关会实时更新瀑布流。

```swift
struct EditableBoard: View {
    @State private var notes = Note.samples
    @State private var columns = 2
    @State private var spacing: CGFloat = 8
    @State private var preload: CGFloat = 100
    @State private var canReorder = true
    @State private var editing = false

    var body: some View {
        VStack {
            VStack(alignment: .leading) {
                Stepper("列数 \(columns)", value: $columns, in: 1...4)
                Text("间距 \(Int(spacing)) pt")
                Slider(value: $spacing, in: 0...20, step: 1)
                Text("预加载 \(Int(preload)) pt")
                Slider(value: $preload, in: 0...500, step: 50)
                Toggle("允许拖动排序", isOn: $canReorder)
                Toggle("编辑", isOn: $editing)
            }
            .padding(.horizontal)

            LazyFallsView(reorderable: $notes) { note in
                VStack(alignment: .leading, spacing: 8) {
                    if editing {
                        Button("删除", role: .destructive) {
                            notes.removeAll { $0.id == note.id }
                        }
                    }
                    Text(note.text)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding()
                .background(.teal.opacity(0.15), in: RoundedRectangle(cornerRadius: 12))
            }
            .columns(columns)
            .spacing(spacing)
            .preloadDistance(preload)
            .canEdite(canReorder)
            .isEditing(editing)
        }
    }
}
```

1. 关闭编辑时，长按卡片 **0.3 秒** 即可看到浮起效果，手指无需先移动。开启编辑后可直接拖动。
2. 跨列移动时，其他卡片实时让位，空位指示预计落点。靠近视口顶部或底部时自动滚动，越靠近边缘滚动越快。
3. 在新位置松手后，库将新顺序写回 `$notes`。取消拖动会保留原顺序。如需跨启动保存排序结果，请在应用中持久化数据。

示例中的**删除**按钮由应用提供，按 ID 从集合移除对应元素。`.canEdite(false)` 只会关闭排序。如果删除也受同一权限控制，请在显示按钮时一并判断权限。

## 配置项

| 修饰符 | 默认值 | 作用 |
| --- | --- | --- |
| `.columns(Int)` | `2` | 等宽列数，小于 1 时按 1 列处理。 |
| `.spacing(CGFloat)` | `8` pt | 同时控制卡片横向间距、纵向间距和四周留白。 |
| `.preloadDistance(CGFloat)` | `100` pt | 视口上方、下方**各自**额外保留的距离。设为 0 可关闭额外预加载。 |
| `.canEdite(Bool)` | `true` | 控制两种排序手势。拖动中关闭会取消本次排序。 |
| `.isEditing(Bool)` | iOS 跟随系统编辑状态，其他平台为 `false` | `true` 可直接拖动，`false` 需要先长按。 |

- 后两项仅对 `LazyFallsView(reorderable:content:)` 生效。`canEdite` 的拼写与[公开接口](Sources/FallsLayout/LazyFallsView.swift)一致。
- 两个初始化方法都保留了 `columns`、`spacing` 和 `preloadDistance` 参数，例如 `LazyFallsView(notes, columns: 3, spacing: 10) { Text($0.text) }`。
- 请在 `.background` 等通用视图修饰符之前调用这些修饰符。同一配置以后一次设置为准。间距和预加载距离为负数或非有限值时按 0 处理。

## 懒加载与状态复用

**数据和身份**　集合必须符合 `RandomAccessCollection`，元素必须符合 `Identifiable`，每个 ID 需要唯一且稳定。排序模式还要求集合符合 `MutableCollection` 和 `RangeReplaceableCollection`。数组适用于两种模式。修改笔记内容时保留原 ID，新增笔记时使用新 ID。

**哪些卡片会挂载？**　布局查询与视口及预加载区域相交的卡片。例如，视口高 800 pt，预加载距离为 100 pt，查询范围就向上和向下各扩展 100 pt。拖动中的卡片即使离开这个范围，也可能继续挂载。预加载会提前创建视图，因此 `onAppear` 可能早于卡片进入屏幕。库本身不会发起网络请求。

| 卡片持续挂载期间 | SwiftUI 如何识别卡片 |
| --- | --- |
| `LazyFallsView(items)` | 使用数据下标和业务 ID。下标变化时，局部状态可能重置。 |
| `LazyFallsView(reorderable: $items)` | 使用业务 ID。排序时局部状态跟随卡片移动。 |

**离屏后会保留什么？**　布局按 ID 缓存测量尺寸，列宽匹配时复用高度。库没有离屏视图复用池。卡片移出视图树后，局部 `@State` 可能丢失。编辑草稿、选中状态等需要长期保留的数据应放在外部模型里。

**为什么会出现位置微调？**　尚未测量的卡片先使用估算高度。实际尺寸回填后，卡片位置和滚动范围可能变化。离屏卡片的内容更新后，旧高度可能暂时用于估算，重新测量后再修正。增大预加载距离能让更多卡片提前完成测量，也会增加同时挂载的视图数量和内存占用。

## 运行示例

用 Xcode 打开 [FallsLayoutDemo.xcodeproj](FallsLayoutDemo/FallsLayoutDemo.xcodeproj)，选择 **FallsLayoutDemo**，在 iPhone 模拟器或真机上运行。工程直接引用上一级目录中的本地 Package。

Demo 默认用五列展示 10,000 张纯色卡片。每次启动时随机生成 50–100 pt 的高度，本次运行期间保持不变。

1. 点击左上角**设置**，调整列数（1–6）、卡片间距（0–20 pt）和预加载距离（0–2,000 pt）。
2. 滚动到列表中部，保持列数不变，对比预加载距离为 0 和 500 pt 时的统计。**当前可见**统计与视口相交的卡片。**预加载**只统计视口外、预加载范围内的卡片。**实际挂载**独立统计视图树中的所有卡片，包括拖动时额外保留的卡片。
3. 点击右上角**编辑**，可直接拖动或点击 **×** 删除。点击**完成**恢复长按排序。重新启动会重置示例数据。

[查看 Demo 源码](FallsLayoutDemo/FallsLayoutDemo.swift) · [查看 Demo 实现说明](FallsLayoutDemo/README.md)

### 回归验证

在已安装 Xcode 和 Python 3 的 macOS 上，从仓库根目录运行以下命令。第一项检查布局、增量更新和拖动落点。第二项实际挂载 SwiftUI 视图，检查懒加载、测高和状态保留。

```sh
python3 Scripts/check_layout.py
workdir="$(mktemp -d)"
xcrun swiftc -parse-as-library Sources/FallsLayout/*.swift Scripts/check_viewport.swift -o "$workdir/check_viewport"
"$workdir/check_viewport"
```
