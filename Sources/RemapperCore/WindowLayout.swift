import Foundation

public enum WindowLayout: String, CaseIterable {
    case leftHalf, rightHalf, centreHalf, topHalf, bottomHalf
    case topLeft, topRight, bottomLeft, bottomRight
    case firstThird, centreThird, lastThird, firstTwoThirds, centreTwoThirds, lastTwoThirds
    case maximise, almostMaximise, maximiseHeight, centre
    case makeSmaller, makeLarger, moveLeft, moveRight, moveUp, moveDown
    case nextDisplay, previousDisplay, restoreWindow

    /// Coordinates are in the display's usable area, excluding its Dock and menu bar.
    public func target(in area: CGRect, current: CGRect) -> CGRect? {
        func tile(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> CGRect {
            CGRect(x: area.minX + x * area.width, y: area.minY + y * area.height, width: w * area.width, height: h * area.height)
        }
        func centred(_ w: CGFloat, _ h: CGFloat) -> CGRect {
            let width = min(w, area.width), height = min(h, area.height)
            return CGRect(x: area.midX - width / 2, y: area.midY - height / 2, width: width, height: height)
        }
        func bounded(_ rect: CGRect) -> CGRect {
            let w = min(rect.width, area.width), h = min(rect.height, area.height)
            return CGRect(x: max(area.minX, min(rect.minX, area.maxX - w)), y: max(area.minY, min(rect.minY, area.maxY - h)), width: w, height: h)
        }
        switch self {
        case .leftHalf: return tile(0, 0, 0.5, 1)
        case .rightHalf: return tile(0.5, 0, 0.5, 1)
        case .centreHalf: return tile(0.25, 0, 0.5, 1)
        case .topHalf: return tile(0, 0, 1, 0.5)
        case .bottomHalf: return tile(0, 0.5, 1, 0.5)
        case .topLeft: return tile(0, 0, 0.5, 0.5)
        case .topRight: return tile(0.5, 0, 0.5, 0.5)
        case .bottomLeft: return tile(0, 0.5, 0.5, 0.5)
        case .bottomRight: return tile(0.5, 0.5, 0.5, 0.5)
        case .firstThird: return tile(0, 0, 1 / 3, 1)
        case .centreThird: return tile(1 / 3, 0, 1 / 3, 1)
        case .lastThird: return WindowThirds.lastThird(in: area)
        case .firstTwoThirds: return WindowThirds.firstTwoThirds(in: area)
        case .centreTwoThirds: return tile(1 / 6, 0, 2 / 3, 1)
        case .lastTwoThirds: return tile(1 / 3, 0, 2 / 3, 1)
        case .maximise: return area
        case .almostMaximise: return centred(area.width * 0.95, area.height * 0.95)
        case .maximiseHeight: return bounded(CGRect(x: current.minX, y: area.minY, width: current.width, height: area.height))
        case .centre: return centred(current.width, current.height)
        case .makeSmaller, .makeLarger:
            let direction: CGFloat = self == .makeLarger ? 1 : -1
            let w = max(160, current.width + direction * area.width * 0.05)
            let h = max(100, current.height + direction * area.height * 0.05)
            return bounded(CGRect(x: current.midX - w / 2, y: current.midY - h / 2, width: w, height: h))
        case .moveLeft: return bounded(current.offsetBy(dx: -area.width * 0.05, dy: 0))
        case .moveRight: return bounded(current.offsetBy(dx: area.width * 0.05, dy: 0))
        case .moveUp: return bounded(current.offsetBy(dx: 0, dy: -area.height * 0.05))
        case .moveDown: return bounded(current.offsetBy(dx: 0, dy: area.height * 0.05))
        case .nextDisplay, .previousDisplay, .restoreWindow: return nil
        }
    }
}
