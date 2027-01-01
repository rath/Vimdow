import Foundation
import CoreGraphics

public enum WindowGeometry {
    public static func apply(
        _ direction: Direction, to frame: CGRect, count: Int = 1,
        anchor: ResizeAnchor? = nil, step: Int = 20
    ) -> CGRect {
        let distance = CGFloat(max(1, step)) * CGFloat(max(1, count))
        let dx: CGFloat = direction == .left ? -distance : direction == .right ? distance : 0
        let dy: CGFloat = direction == .up ? -distance : direction == .down ? distance : 0
        guard let anchor else { return frame.offsetBy(dx: dx, dy: dy) }
        switch anchor {
        case .topLeft:
            return CGRect(x: frame.minX, y: frame.minY,
                          width: max(1, frame.width + dx), height: max(1, frame.height + dy))
        case .bottomRight:
            let width = max(1, frame.width - dx)
            let height = max(1, frame.height - dy)
            return CGRect(x: frame.maxX - width, y: frame.maxY - height, width: width, height: height)
        }
    }

    /// Stops edges that a resize moves outward at `bounds`. Edges already
    /// outside `bounds` stay put, and edges moving inward are unaffected.
    public static func limitGrowth(from frame: CGRect, to resized: CGRect, within bounds: CGRect,
                                   anchor: ResizeAnchor? = nil) -> CGRect {
        let minX = max(resized.minX, min(bounds.minX, frame.minX))
        let minY = max(resized.minY, min(bounds.minY, frame.minY))
        // With a very large count, adding the requested size to the new origin
        // can lose the fixed corner to rounding. Keep it from the original frame.
        if anchor == .bottomRight {
            return CGRect(x: minX, y: minY, width: frame.maxX - minX, height: frame.maxY - minY)
        }
        let maxX = min(resized.maxX, max(bounds.maxX, frame.maxX))
        let maxY = min(resized.maxY, max(bounds.maxY, frame.maxY))
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    /// Places `frame` on `bounds`, the usable area of its display. Edges and the
    /// center keep the size; halves meet at a whole point, so they tile exactly.
    public static func place(_ placement: Placement, frame: CGRect, within bounds: CGRect) -> CGRect {
        func moved(to origin: CGPoint) -> CGRect { CGRect(origin: origin, size: frame.size) }
        let splitX = bounds.midX.rounded(.down), splitY = bounds.midY.rounded(.down)
        switch placement {
        case .edge(.left): return moved(to: CGPoint(x: bounds.minX, y: frame.minY))
        case .edge(.right): return moved(to: CGPoint(x: bounds.maxX - frame.width, y: frame.minY))
        case .edge(.up): return moved(to: CGPoint(x: frame.minX, y: bounds.minY))
        case .edge(.down): return moved(to: CGPoint(x: frame.minX, y: bounds.maxY - frame.height))
        case .center:
            return moved(to: CGPoint(x: (bounds.midX - frame.width / 2).rounded(),
                                     y: (bounds.midY - frame.height / 2).rounded()))
        case .half(.left): return CGRect(x: bounds.minX, y: bounds.minY, width: splitX - bounds.minX, height: bounds.height)
        case .half(.right): return CGRect(x: splitX, y: bounds.minY, width: bounds.maxX - splitX, height: bounds.height)
        case .half(.up): return CGRect(x: bounds.minX, y: bounds.minY, width: bounds.width, height: splitY - bounds.minY)
        case .half(.down): return CGRect(x: bounds.minX, y: splitY, width: bounds.width, height: bounds.maxY - splitY)
        case .fill: return bounds
        }
    }

    public static func transfer(_ frame: CGRect, from source: CGRect, to target: CGRect) -> CGRect {
        let width = min(frame.width, target.width)
        let height = min(frame.height, target.height)
        return CGRect(x: min(max(target.minX + frame.minX - source.minX, target.minX), target.maxX - width),
                      y: min(max(target.minY + frame.minY - source.minY, target.minY), target.maxY - height),
                      width: width, height: height)
    }

    public static func screenIndex(for frame: CGRect, screens: [CGRect]) -> Int? {
        guard !screens.isEmpty else { return nil }
        // A window can straddle displays or have its top-left corner off screen.
        // Prefer the display containing most of it, then the nearest display.
        func area(_ screen: CGRect) -> CGFloat {
            let overlap = screen.intersection(frame)
            return overlap.isNull ? 0 : overlap.width * overlap.height
        }
        func distance(_ screen: CGRect) -> CGFloat {
            let dx = max(screen.minX - frame.midX, 0, frame.midX - screen.maxX)
            let dy = max(screen.minY - frame.midY, 0, frame.midY - screen.maxY)
            return dx * dx + dy * dy
        }
        return screens.indices.max { lhs, rhs in
            let left = area(screens[lhs]), right = area(screens[rhs])
            return left == right ? distance(screens[lhs]) > distance(screens[rhs]) : left < right
        }
    }

    /// AX/Quartz uses a top-left origin; AppKit uses the primary display's bottom-left origin.
    public static func appKitFrame(from frame: CGRect, primaryHeight: CGFloat) -> CGRect {
        CGRect(x: frame.minX, y: primaryHeight - frame.maxY, width: frame.width, height: frame.height)
    }

    /// The inverse of `appKitFrame(from:primaryHeight:)`; the vertical flip undoes itself.
    public static func quartzFrame(from frame: CGRect, primaryHeight: CGFloat) -> CGRect {
        appKitFrame(from: frame, primaryHeight: primaryHeight)
    }
}

public enum WindowSelection {
    public static func index(
        in windows: [WindowInfo], current: UUID?, step: Int, count: Int = 1, query: String? = nil
    ) -> Int? {
        guard !windows.isEmpty, step != 0 else { return nil }
        let direction = step < 0 ? -1 : 1
        let start = windows.firstIndex(where: { $0.id == current })
        let repetitions = max(1, count)
        guard let query else {
            let distance = min(repetitions, windows.count)
            guard let start else { return direction > 0 ? distance - 1 : windows.count - distance }
            return min(windows.count - 1, max(0, start + direction * distance))
        }
        let origin = start ?? (direction > 0 ? windows.count - 1 : 0)
        let matches = (1...windows.count).compactMap { offset -> Int? in
            let index = (origin + direction * offset + windows.count) % windows.count
            return windows[index].name.range(of: query, options: .caseInsensitive) != nil ? index : nil
        }
        guard !matches.isEmpty else { return nil }
        return matches[(repetitions - 1) % matches.count]
    }

    public static func nextPage(after offset: Int?, count: Int) -> Int {
        guard let offset, offset + 9 < count else { return 0 }
        return offset + 9
    }
}
