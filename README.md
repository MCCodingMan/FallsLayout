# FallsLayout

**English** · [简体中文](README.zh-CN.md)

[![Swift 6.4](https://img.shields.io/badge/Swift-6.4-F05138?logo=swift&logoColor=white)](Package.swift)
[![iOS 16+](https://img.shields.io/badge/iOS-16%2B-222222?logo=apple)](Package.swift)
[![macOS 13+](https://img.shields.io/badge/macOS-13%2B-222222?logo=apple)](Package.swift)
[![Swift Package Manager](https://img.shields.io/badge/SwiftPM-compatible-27864A)](Package.swift)

A pure SwiftUI masonry grid for iOS and macOS. Give `LazyFallsView` a collection and a card view. It measures each card at the column width, places it in the shortest column, and handles vertical scrolling. No height callback or third-party dependency is required.

| Drag to reorder | Scroll at the edge | Inspect lazy loading |
| :---: | :---: | :---: |
| [![Card 2 lifts and swaps places with card 3](Docs/Media/reorder.gif)](Docs/Media/FallsLayout.mp4) | [![Card 17 stays under the finger while the grid scrolls](Docs/Media/edge-scroll.gif)](Docs/Media/FallsLayout.mp4) | [<img src="Docs/Media/settings.png" width="244" alt="Demo settings with visible, preloaded and mounted card counts">](Docs/Media/settings.png) |

**[Watch the demo video · MP4 · 29 seconds](Docs/Media/FallsLayout.mp4)**  
00:00 Long press and drag · 00:11 Edit and delete · 00:17 Scroll down and back up while dragging

[Installation](#installation) · [Quick start](#quick-start) · [Reordering](#reordering) · [Configuration](#configuration) · [Lazy loading and state](#lazy-loading-and-state) · [Run the demo](#run-the-demo)

## Features

- **Self-sizing cards.** Mix text, photos and custom SwiftUI content. Cards can change height after appearing.
- **Lazy loading.** Choose how far above and below the viewport to mount cards. The layout caches measurements and recomputes positions from the first affected item.
- **Live configuration.** Change the column count, spacing and preload distance with SwiftUI state.
- **Drag reordering.** Cards lift, make room and settle into the previewed gap. Drag near either vertical edge to scroll. The bound collection changes once on a successful move.
- **Included iOS demo.** Try 10,000 cards, delete items and inspect live counts. The app supplies the controls and counters.

## Installation

The [package manifest](Package.swift) requires Swift tools 6.4 or later and targets iOS 16+ and macOS 13+. The library product and import name are both `FallsLayout`.

**Xcode** — Choose **File → Add Package Dependencies…** and enter `https://github.com/MCCodingMan/FallsLayout.git`. Select **Up to Next Major Version** starting at `1.0.0`, then add the `FallsLayout` product to your app target. For a local checkout, choose **Add Local…** and select the folder containing [Package.swift](Package.swift).

**Swift Package Manager** — Here is a complete `Package.swift` for a package named `Gallery`. In an existing package, merge the package dependency and the product dependency into the appropriate lists.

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

## Quick start

Use `LazyFallsView(items)` for a display-only grid. It owns its `ScrollView`, so give it a bounded height and avoid nesting it in another vertical scroll view.

```swift
import SwiftUI
import FallsLayout

struct Note: Identifiable {
    let id: Int
    let text: String

    static let samples = [
        Note(id: 1, text: "Buy coffee"),
        Note(id: 2, text: "Take the coastal trail and stop for lunch at the lighthouse."),
        Note(id: 3, text: "Book train tickets"),
        Note(id: 4, text: "Pick up the photos on Friday afternoon.")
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

The text wraps at the available column width. For a photo with known dimensions, use its aspect ratio to reserve space while it loads. A card can also provide its own height with `.frame(height:)`.

## Reordering

Add this view below `NoteBoard` in the same file. Pass a binding to `reorderable:` and ordinary values to the modifiers. The sliders and toggles update the same grid.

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
                Stepper("Columns: \(columns)", value: $columns, in: 1...4)
                Text("Spacing: \(Int(spacing)) pt")
                Slider(value: $spacing, in: 0...20, step: 1)
                Text("Preload: \(Int(preload)) pt")
                Slider(value: $preload, in: 0...500, step: 50)
                Toggle("Allow reordering", isOn: $canReorder)
                Toggle("Edit", isOn: $editing)
            }
            .padding(.horizontal)

            LazyFallsView(reorderable: $notes) { note in
                VStack(alignment: .leading, spacing: 8) {
                    if editing {
                        Button("Delete", role: .destructive) {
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

1. With editing off, hold a card for **0.3 seconds**. It lifts before you move. With editing on, drag directly.
2. Move across columns to preview the insertion point. Hold near the top or bottom edge to scroll. Scrolling accelerates toward the edge.
3. Release over a new position to write the move to `$notes`. A cancelled drag leaves the order unchanged. Persist the resulting order in your app if needed.

The app owns the **Delete** button and removes the item by ID. `.canEdite(false)` disables sorting only. If the same permission also controls deletion, check it when showing the button.

## Configuration

| Modifier | Default | Behavior |
| --- | --- | --- |
| `.columns(Int)` | `2` | Equal-width columns. Values below 1 become 1. |
| `.spacing(CGFloat)` | `8` pt | Horizontal and vertical gaps plus outer insets. |
| `.preloadDistance(CGFloat)` | `100` pt | Extra distance on **each** side of the viewport. Set to 0 to remove the extra range. |
| `.canEdite(Bool)` | `true` | Enables both sorting gestures. Turning it off cancels an active drag. |
| `.isEditing(Bool)` | iOS edit mode, otherwise `false` | `true` starts a direct drag. `false` requires a long press. |

- The last two modifiers apply only to `LazyFallsView(reorderable:content:)`. The spelling `canEdite` matches the [public API](Sources/FallsLayout/LazyFallsView.swift).
- Both initializers still accept `columns`, `spacing` and `preloadDistance`, for example `LazyFallsView(notes, columns: 3, spacing: 10) { Text($0.text) }`.
- Apply these modifiers before general view modifiers such as `.background`. The last value wins. Negative or nonfinite spacing and preload values become zero.

## Lazy loading and state

**Data and identity.** Use a `RandomAccessCollection` of `Identifiable` items with unique, stable IDs. Sorting also requires `MutableCollection` and `RangeReplaceableCollection`. An array works in both modes. Keep the same ID when editing a note. Give a new note its own ID.

**What stays mounted?** The grid queries card frames that intersect the viewport plus the preload range. For an 800 pt viewport with a 100 pt preload, the range extends 100 pt above and 100 pt below. A dragged card can remain mounted outside that range. Preloading creates views and can trigger `onAppear` before a card is visible. The library does not fetch network data.

| While a card stays mounted | SwiftUI identity |
| --- | --- |
| `LazyFallsView(items)` | Data index and item ID. Moving to another index can reset local state. |
| `LazyFallsView(reorderable: $items)` | Item ID. Local state follows the item when reordered. |

**What survives scrolling?** The layout caches measured sizes by ID and reuses a height when the column width matches. It does not keep an offscreen view pool. Once a card leaves the view tree, its local `@State` can be lost. Store drafts, selections and other persistent values in the model.

**Why can the grid shift?** The layout estimates unmeasured heights. As real sizes arrive, positions and scroll extent can change. A cached height for an updated offscreen card may be used until it is measured again. Increasing the preload distance prepares more cards before they appear and keeps more views in memory.

## Run the demo

Open [FallsLayoutDemo.xcodeproj](FallsLayoutDemo/FallsLayoutDemo.xcodeproj) in Xcode, select **FallsLayoutDemo** and run it on an iPhone simulator or device. The project references the local package one directory above it.

The demo starts with five columns and 10,000 colored cards. Heights are randomly chosen once per launch between 50 and 100 pt. The demo UI is in Chinese.

1. Tap **设置** (Settings). Try 1–6 columns, 0–20 pt spacing and 0–2,000 pt preload.
2. Scroll halfway down. Compare preload 0 and 500 pt at the same column count. **当前可见** counts cards intersecting the viewport. **预加载** counts offscreen cards in the extra range. **实际挂载** independently counts all mounted cards, including any retained drag source.
3. Tap **编辑** (Edit) to drag directly or delete with **×**. Tap **完成** (Done) to return to long-press sorting. Relaunching resets the sample data.

[Demo source](FallsLayoutDemo/FallsLayoutDemo.swift) · [Demo notes in Chinese](FallsLayoutDemo/README.md)

### Regression checks

Run from the repository root on macOS with Xcode and Python 3. The first check exercises placement, incremental updates and drag targets. The second hosts SwiftUI views to check mounting, measurement and state.

```sh
python3 Scripts/check_layout.py
workdir="$(mktemp -d)"
xcrun swiftc -parse-as-library Sources/FallsLayout/*.swift Scripts/check_viewport.swift -o "$workdir/check_viewport"
"$workdir/check_viewport"
```
