import CoreGraphics

struct TerminalBlockVisualLayout: Equatable {
    let ranges: [Range<Int>]
    let rowOffsets: [CGFloat]
    let blockFrames: [CGRect]
    let hiddenRows: Set<Int>
    let collapsedVisibleRows: [Int: Int]
    let fullyCollapsedRangeStarts: Set<Int>

    static func make(
        ranges: [Range<Int>],
        rowCount: Int,
        cellHeight: CGFloat,
        viewportHeight: CGFloat,
        lastContentRow: Int,
        collapsedRangeStarts: Set<Int> = [],
        collapsedVisibleRows: [Int: Int] = [:],
        contentPadding: CGFloat = 20,
        blockSpacing: CGFloat = 10,
        topInset: CGFloat = 0,
        collapsedBlockHeight: CGFloat = 26,
        graphicalGapRows: Set<Int> = [],
        graphicalTopGap: CGFloat = 0,
        atScrollBottom: Bool = false
    ) -> TerminalBlockVisualLayout {
        guard rowCount > 0 else {
            return TerminalBlockVisualLayout(
                ranges: ranges,
                rowOffsets: [],
                blockFrames: [],
                hiddenRows: [],
                collapsedVisibleRows: [:],
                fullyCollapsedRangeStarts: []
            )
        }

        // All collapsed blocks are fully collapsed — hide everything, show only the fold button.
        let fullyCollapsedRangeStarts = Set(ranges.compactMap { range -> Int? in
            guard collapsedRangeStarts.contains(range.lowerBound), range.count > 1 else { return nil }
            return range.lowerBound
        })

        // For non-fully-collapsed blocks, keep the existing 1-visible-row behaviour.
        let resolvedCollapsedVisibleRows = Dictionary(uniqueKeysWithValues: ranges.compactMap {
            range -> (Int, Int)? in
            guard collapsedRangeStarts.contains(range.lowerBound),
                  range.count > 1,
                  !fullyCollapsedRangeStarts.contains(range.lowerBound) else { return nil }
            let preferredRow = collapsedVisibleRows[range.lowerBound]
                .flatMap { range.contains($0) ? $0 : nil }
                ?? range.lowerBound
            return (range.lowerBound, preferredRow)
        })

        var rowOffsets = Array(repeating: CGFloat.zero, count: rowCount)
        var hiddenRows: Set<Int> = []
        var gappedRangeStarts: Set<Int> = []
        var accumulatedOffset: CGFloat = ranges.isEmpty ? 0 : topInset
        var rangeIndex = 0
        for row in 0..<rowCount {
            if rangeIndex < ranges.count, row == ranges[rangeIndex].lowerBound {
                if rangeIndex > 0 {
                    let precedingRange = ranges[rangeIndex - 1]
                    let gap = precedingRange.upperBound..<ranges[rangeIndex].lowerBound
                    if !gap.isEmpty {
                        hiddenRows.formUnion(gap)
                        accumulatedOffset -= CGFloat(gap.count) * cellHeight
                    }
                }
                let isFullyCollapsed = fullyCollapsedRangeStarts.contains(ranges[rangeIndex].lowerBound)
                if !isFullyCollapsed {
                    accumulatedOffset += contentPadding
                }
            }

            let range = rangeIndex < ranges.count ? ranges[rangeIndex] : nil
            let isFullyCollapsed = range.map { fullyCollapsedRangeStarts.contains($0.lowerBound) } ?? false
            let collapsedVisibleRow = range.flatMap { resolvedCollapsedVisibleRows[$0.lowerBound] }
            let isCollapsed = collapsedVisibleRow != nil

            // Insert a gap above the first graphical-listing row so the folder
            // icons don't butt up against the command line above them.
            if graphicalTopGap > 0, graphicalGapRows.contains(row),
               let range, !isFullyCollapsed, !isCollapsed {
                accumulatedOffset += graphicalTopGap
                gappedRangeStarts.insert(range.lowerBound)
            }

            if isFullyCollapsed, let range, range.contains(row) {
                hiddenRows.insert(row)
                rowOffsets[row] = accumulatedOffset
            } else if let range, let collapsedVisibleRow, range.contains(row) {
                if row != collapsedVisibleRow { hiddenRows.insert(row) }
                rowOffsets[row] = accumulatedOffset - CGFloat(row - range.lowerBound) * cellHeight
            } else {
                rowOffsets[row] = accumulatedOffset
            }

            if rangeIndex < ranges.count, row + 1 == ranges[rangeIndex].upperBound {
                if isFullyCollapsed {
                    // Subtract all rows' natural heights, then add the fixed collapsed visual space.
                    accumulatedOffset -= CGFloat(ranges[rangeIndex].count) * cellHeight
                    accumulatedOffset += collapsedBlockHeight + blockSpacing
                } else if isCollapsed {
                    accumulatedOffset -= CGFloat(ranges[rangeIndex].count - 1) * cellHeight
                    accumulatedOffset += contentPadding + blockSpacing
                } else {
                    accumulatedOffset += contentPadding + blockSpacing
                }
                rangeIndex += 1
            }
        }

        var blockFrames = ranges.map { range -> CGRect in
            if fullyCollapsedRangeStarts.contains(range.lowerBound) {
                let startVisualY = rowOffsets.indices.contains(range.lowerBound)
                    ? CGFloat(range.lowerBound) * cellHeight + rowOffsets[range.lowerBound]
                    : 0
                return CGRect(x: 0, y: startVisualY, width: 0, height: collapsedBlockHeight)
            }
            let visibleRow = resolvedCollapsedVisibleRows[range.lowerBound] ?? range.lowerBound
            let firstOffset = rowOffsets.indices.contains(visibleRow) ? rowOffsets[visibleRow] : 0
            let visibleRowCount = resolvedCollapsedVisibleRows[range.lowerBound] != nil
                ? 1 : range.count
            // The gap is inserted inside the block, below its first row, so the
            // block has to grow by the same amount to keep enclosing its content.
            let extraGap = gappedRangeStarts.contains(range.lowerBound) ? graphicalTopGap : 0
            return CGRect(
                x: 0,
                y: CGFloat(visibleRow) * cellHeight + firstOffset - contentPadding,
                width: 0,
                height: CGFloat(visibleRowCount) * cellHeight + contentPadding * 2 + extraGap
            )
        }

        let clampedLastRow = min(max(0, lastContentRow), rowCount - 1)
        var contentBottom = CGFloat(clampedLastRow + 1) * cellHeight + rowOffsets[clampedLastRow]
        for (index, range) in ranges.enumerated() where range.lowerBound <= clampedLastRow {
            contentBottom = max(contentBottom, blockFrames[index].maxY)
        }
        // When viewing the live bottom of the terminal, pin content to the
        // viewport bottom so the active prompt is always at the bottom edge
        // (Warp-style). When scrolled into history, use standard overflow
        // clamping so old blocks read naturally from the top.
        let shift: CGFloat = (atScrollBottom && !ranges.isEmpty)
            ? viewportHeight - contentBottom
            : -max(0, contentBottom - viewportHeight)
        if shift != 0 {
            rowOffsets = rowOffsets.map { $0 + shift }
            blockFrames = blockFrames.map { $0.offsetBy(dx: 0, dy: shift) }
        }

        return TerminalBlockVisualLayout(
            ranges: ranges,
            rowOffsets: rowOffsets,
            blockFrames: blockFrames,
            hiddenRows: hiddenRows,
            collapsedVisibleRows: resolvedCollapsedVisibleRows,
            fullyCollapsedRangeStarts: fullyCollapsedRangeStarts
        )
    }

    func blockRange(at visualY: CGFloat) -> Range<Int>? {
        for index in blockFrames.indices.reversed() {
            let frame = blockFrames[index]
            if frame.minY <= visualY, visualY < frame.maxY { return ranges[index] }
        }
        return nil
    }

    func row(at visualY: CGFloat, cellHeight: CGFloat, nearest: Bool) -> Int? {
        for row in rowOffsets.indices where !hiddenRows.contains(row) {
            let minY = CGFloat(row) * cellHeight + rowOffsets[row]
            if minY <= visualY, visualY < minY + cellHeight { return row }
        }
        if let range = blockRange(at: visualY) {
            if let visibleRow = collapsedVisibleRows[range.lowerBound] { return visibleRow }
            let contentTop = CGFloat(range.lowerBound) * cellHeight + rowOffsets[range.lowerBound]
            return visualY < contentTop ? range.lowerBound : range.upperBound - 1
        }
        guard nearest else { return nil }
        return rowOffsets.indices.filter { !hiddenRows.contains($0) }.min { lhs, rhs in
            let lhsCenter = CGFloat(lhs) * cellHeight + rowOffsets[lhs] + cellHeight / 2
            let rhsCenter = CGFloat(rhs) * cellHeight + rowOffsets[rhs] + cellHeight / 2
            return abs(lhsCenter - visualY) < abs(rhsCenter - visualY)
        }
    }
}
