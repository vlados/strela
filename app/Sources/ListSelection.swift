import Foundation

/// Click and arrow-key rules for the torrent list. The list draws its own rows, so it
/// also has to decide what a click means; the rules live here, apart from the views.
struct ListSelection: Equatable {
    var selected: Set<Int> = []
    /// Where a Shift-click or Shift-arrow range starts.
    var anchor: Int?
    /// The row the arrow keys move from.
    var cursor: Int?

    mutating func click(_ id: Int, in order: [Int], command: Bool, shift: Bool) {
        if command {
            if selected.contains(id) { selected.remove(id) } else { selected.insert(id) }
            anchor = id
        } else if shift, let range = Self.range(from: anchor, to: id, in: order) {
            selected = range
        } else {
            selected = [id]
            anchor = id
        }
        cursor = id
    }

    /// `step` is -1 for up and 1 for down; `extend` is true while Shift is held.
    mutating func move(_ step: Int, in order: [Int], extend: Bool) {
        guard !order.isEmpty else { return }
        let target: Int
        if let cursor, let index = order.firstIndex(of: cursor) {
            target = order[min(order.count - 1, max(0, index + step))]
        } else if let known = order.first(where: selected.contains) {
            // Selected some other way (a new torrent, a menu command): start from there.
            let index = order.firstIndex(of: known)!
            target = order[min(order.count - 1, max(0, index + step))]
        } else {
            target = step > 0 ? order[0] : order[order.count - 1]
        }
        if extend, let range = Self.range(from: anchor, to: target, in: order) {
            selected = range
        } else {
            selected = [target]
            anchor = target
        }
        cursor = target
    }

    private static func range(from anchor: Int?, to id: Int, in order: [Int]) -> Set<Int>? {
        guard let anchor, let a = order.firstIndex(of: anchor), let b = order.firstIndex(of: id) else { return nil }
        return Set(order[min(a, b)...max(a, b)])
    }
}
