// 改列宽时重排软折行（common/buffer/BufferReflow.ts）

/// 变宽：把每组软折行的内容往前并，返回要删掉的行，格式是 [起点, 个数, 起点, 个数, …]
func reflowLargerGetLinesToRemove(_ lines: CircularList<BufferLine>, _ oldCols: Int, _ newCols: Int,
                                  _ bufferAbsoluteY: Int, _ nullCell: CellData, _ reflowCursorLine: Bool) -> [Int] {
    var toRemove: [Int] = []

    var y = 0
    while y < lines.length - 1 {
        defer { y += 1 }

        guard let firstLine = lines.get(y), var nextLine = lines.get(y + 1), nextLine.isWrapped else { continue }

        var i = y + 1
        var wrappedLines = [firstLine]
        while i < lines.length && nextLine.isWrapped {
            wrappedLines.append(nextLine)
            i += 1
            guard let line = lines.get(i) else { break }
            nextLine = line
        }

        if !reflowCursorLine && bufferAbsoluteY >= y && bufferAbsoluteY < i {
            // 光标所在的逻辑行不动，留给前台程序自己重画
            y += wrappedLines.count - 1
            continue
        }

        var destLineIndex = 0
        var destCol = getWrappedLineTrimmedLength(wrappedLines, destLineIndex, oldCols)
        var srcLineIndex = 1
        var srcCol = 0
        while srcLineIndex < wrappedLines.count && destLineIndex < wrappedLines.count {
            let srcTrimmedLength = getWrappedLineTrimmedLength(wrappedLines, srcLineIndex, oldCols)
            let cellsToCopy = min(srcTrimmedLength - srcCol, newCols - destCol)

            wrappedLines[destLineIndex].copyCellsFrom(wrappedLines[srcLineIndex], srcCol, destCol, cellsToCopy, false)

            destCol += cellsToCopy
            if destCol == newCols {
                destLineIndex += 1
                destCol = 0
            }
            srcCol += cellsToCopy
            if srcCol == srcTrimmedLength {
                srcLineIndex += 1
                srcCol = 0
            }

            // 行尾正好剩宽字符的前半格：挪到下一行开头
            if destCol == 0 && destLineIndex != 0 && destLineIndex < wrappedLines.count
                && wrappedLines[destLineIndex - 1].getWidth(newCols - 1) == 2 {
                wrappedLines[destLineIndex].copyCellsFrom(wrappedLines[destLineIndex - 1], newCols - 1, destCol, 1, false)
                destCol += 1
                wrappedLines[destLineIndex - 1].setCell(newCols - 1, nullCell)
            }
        }

        if destLineIndex < wrappedLines.count {
            wrappedLines[destLineIndex].replaceCells(destCol, newCols, nullCell)
        }

        var countToRemove = 0
        for i in (1..<wrappedLines.count).reversed() {
            if i > destLineIndex || wrappedLines[i].getTrimmedLength() == 0 {
                countToRemove += 1
            } else {
                break
            }
        }

        if countToRemove > 0 {
            toRemove.append(y + wrappedLines.count - countToRemove)
            toRemove.append(countToRemove)
        }

        y += wrappedLines.count - 1
    }
    return toRemove
}

/// 算出删完之后每个位置该放原来的哪一行，顺带发删除事件
func reflowLargerCreateNewLayout(_ lines: CircularList<BufferLine>,
                                 _ toRemove: [Int]) -> (layout: [Int], countRemoved: Int) {
    var layout: [Int] = []
    var nextToRemoveIndex = 0
    var countRemovedSoFar = 0
    var i = 0
    while i < lines.length {
        if nextToRemoveIndex < toRemove.count && toRemove[nextToRemoveIndex] == i {
            let countToRemove = toRemove[nextToRemoveIndex + 1]
            lines.onDelete?(i - countRemovedSoFar, countToRemove)
            i += countToRemove
            countRemovedSoFar += countToRemove
            nextToRemoveIndex += 2
        } else {
            layout.append(i)
            i += 1
        }
    }
    return (layout, countRemovedSoFar)
}

func reflowLargerApplyNewLayout(_ lines: CircularList<BufferLine>, _ newLayout: [Int]) {
    // 先把行都取出来，免得边写边盖
    let newLayoutLines = newLayout.map { lines.get($0) }
    for (i, line) in newLayoutLines.enumerated() {
        lines.set(i, line)
    }
    lines.length = newLayout.count
}

/// 变窄：算出一组软折行重排后每一段有几格。除最后一段外只会是 newCols，或者（行尾放不下宽字符时）newCols - 1
func reflowSmallerGetNewLineLengths(_ wrappedLines: [BufferLine], _ oldCols: Int, _ newCols: Int) -> [Int] {
    var newLineLengths: [Int] = []
    var cellsNeeded = 0
    for i in wrappedLines.indices {
        cellsNeeded += getWrappedLineTrimmedLength(wrappedLines, i, oldCols)
    }

    var srcCol = 0
    var srcLine = 0
    var cellsAvailable = 0
    while cellsAvailable < cellsNeeded {
        if cellsNeeded - cellsAvailable < newCols {
            newLineLengths.append(cellsNeeded - cellsAvailable)
            break
        }
        srcCol += newCols
        let oldTrimmedLength = getWrappedLineTrimmedLength(wrappedLines, srcLine, oldCols)
        if srcCol > oldTrimmedLength {
            srcCol -= oldTrimmedLength
            srcLine += 1
        }
        let endsWithWide = srcLine < wrappedLines.count && wrappedLines[srcLine].getWidth(srcCol - 1) == 2
        if endsWithWide {
            srcCol -= 1
        }
        let lineLength = endsWithWide ? newCols - 1 : newCols
        newLineLengths.append(lineLength)
        cellsAvailable += lineLength
    }

    return newLineLengths
}

/// 软折行里第 i 段的有效格数
func getWrappedLineTrimmedLength(_ lines: [BufferLine], _ i: Int, _ cols: Int) -> Int {
    guard i < lines.count else { return 0 }
    if i == lines.count - 1 {
        return lines[i].getTrimmedLength()
    }
    // 末格空着、下一段又以宽字符开头：那一格是宽字符放不下留的空，不算内容
    let endsInNull = !lines[i].hasContent(cols - 1) && lines[i].getWidth(cols - 1) == 1
    let followingLineStartsWithWide = lines[i + 1].getWidth(0) == 2
    if endsInNull && followingLineStartsWithWide {
        return cols - 1
    }
    return cols
}
