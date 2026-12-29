import SwiftUI

let fallsMeasurementEpsilon: CGFloat = 0.5

/// 只有已测量的 ID 占用缓存。中间结果不发布，视图只观察位置快照。
final class FallsMeasurements<ID: Hashable>: ObservableObject {
    private var sizes: [ID: CGSize] = [:]

    func heights<Item: Identifiable>(for items: [Item], columnWidth: CGFloat, estimate: CGFloat) -> [CGFloat]
    where Item.ID == ID {
        guard !sizes.isEmpty else { return Array(repeating: estimate, count: items.count) }
        var retained: [ID: CGSize] = [:]
        let heights = items.map { item in
            guard let size = sizes[item.id] else { return estimate }
            retained[item.id] = size
            return abs(size.width - columnWidth) < fallsMeasurementEpsilon ? size.height : estimate
        }
        sizes = retained
        return heights
    }

    func record(_ size: CGSize, for id: ID, columnWidth: CGFloat) -> Bool {
        guard size.width > 0, size.width.isFinite, size.height > 0, size.height.isFinite,
              abs(size.width - columnWidth) < fallsMeasurementEpsilon else { return false }
        if let old = sizes[id], abs(old.width - size.width) < fallsMeasurementEpsilon,
           abs(old.height - size.height) < fallsMeasurementEpsilon { return false }
        sizes[id] = size
        return true
    }
}
