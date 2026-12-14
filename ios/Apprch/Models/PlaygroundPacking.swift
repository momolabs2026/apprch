import Foundation

/// How big a Home widget is. Small is a square, Medium spans both columns, Large is a big square.
enum WidgetSize: String, Codable, CaseIterable, Identifiable {
    case small, medium, large

    var id: String { rawValue }

    var title: String {
        switch self {
        case .small: return "Small"
        case .medium: return "Medium"
        case .large: return "Large"
        }
    }

    var letter: String { String(title.prefix(1)) }
}

/// Lays Home widgets out in two columns.
enum PlaygroundPacking {
    enum Row<Item> {
        case pair(Item, Item?)
        case full(Item)
    }

    /// Like iOS: a Small waits in its row for the next Small, even if wider widgets come between,
    /// so two Smalls always sit side by side and no gap is left beside a lone one.
    static func rows<Item>(_ items: [Item], isSmall: (Item) -> Bool) -> [Row<Item>] {
        var rows: [Row<Item>] = []
        var openRow: Int?
        for item in items {
            if isSmall(item) {
                if let index = openRow, case .pair(let first, nil) = rows[index] {
                    rows[index] = .pair(first, item)
                    openRow = nil
                } else {
                    rows.append(.pair(item, nil))
                    openRow = rows.count - 1
                }
            } else {
                rows.append(.full(item))
            }
        }
        return rows
    }
}
