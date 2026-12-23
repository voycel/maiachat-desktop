import Foundation

/// Result of laying out the right-dock tab bar into complete visible tabs and overflow tabs.
/// Guarantees no tab is ever sliced in half when the inspector column is narrowed.
public struct StudioDockTabPartition: Equatable, Sendable {
    public let visible: [String]
    public let overflow: [String]

    public init(visible: [String], overflow: [String]) {
        self.visible = visible
        self.overflow = overflow
    }
}

/// Pure, deterministic priority-overflow layout for Code Studio's right utility dock tab bar.
public enum StudioDockTabLayout {
    /// Partitions `tabIDs` into complete tabs that fit cleanly inside `availableWidth`
    /// and overflow tabs placed into the trailing `>` overflow menu.
    ///
    /// Rules:
    /// 1. If all tabs fit inside `availableWidth`, `overflow` is empty (no arrow shown).
    /// 2. When narrower, space is reserved for `overflowControlWidth + spacing` and only
    ///    whole tabs that fit completely are kept in `visible` (at least one tab is always kept).
    /// 3. If `selectedTabID` would have fallen into `overflow`, it is promoted into the last
    ///    visible slot (displacing rightmost non-selected visible tabs as needed to stay within
    ///    budget) so the active panel is always clearly shown without ever clipping a label.
    public static func compute(
        tabIDs: [String],
        measuredWidths: [String: Double],
        selectedTabID: String,
        availableWidth: Double,
        spacing: Double = 4,
        overflowControlWidth: Double = 46,
        fallbackTabWidth: Double = 68
    ) -> StudioDockTabPartition {
        guard !tabIDs.isEmpty else {
            return StudioDockTabPartition(visible: [], overflow: [])
        }
        guard availableWidth > 0 else {
            return StudioDockTabPartition(visible: tabIDs, overflow: [])
        }

        func width(of id: String) -> Double {
            max(28, measuredWidths[id] ?? fallbackTabWidth)
        }

        let totalSpacing = Double(max(0, tabIDs.count - 1)) * spacing
        let fullWidth = tabIDs.reduce(0.0) { $0 + width(of: $1) } + totalSpacing
        if fullWidth <= availableWidth + 0.5 {
            return StudioDockTabPartition(visible: tabIDs, overflow: [])
        }

        let budget = max(0, availableWidth - overflowControlWidth - spacing)
        var visible: [String] = []
        var usedWidth: Double = 0

        for id in tabIDs {
            let w = width(of: id)
            let needed = visible.isEmpty ? w : (usedWidth + spacing + w)
            if needed <= budget + 0.5 || visible.isEmpty {
                visible.append(id)
                usedWidth = needed
            } else {
                break
            }
        }

        // If the active tab fell into overflow, promote it into visible while staying within budget.
        if tabIDs.contains(selectedTabID), !visible.contains(selectedTabID) {
            let selectedWidth = width(of: selectedTabID)
            var promoted = visible
            var currentWidth = usedWidth

            while !promoted.isEmpty {
                let candidateWidth = currentWidth + spacing + selectedWidth
                if candidateWidth <= budget + 0.5 {
                    break
                }
                let removed = promoted.removeLast()
                let removedW = width(of: removed)
                currentWidth = promoted.isEmpty ? 0 : (currentWidth - spacing - removedW)
            }
            promoted.append(selectedTabID)
            visible = promoted
        }

        let visibleSet = Set(visible)
        let overflow = tabIDs.filter { !visibleSet.contains($0) }
        return StudioDockTabPartition(visible: visible, overflow: overflow)
    }
}
