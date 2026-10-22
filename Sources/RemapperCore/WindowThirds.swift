import Foundation

/// Complementary layouts in the current display's usable rectangle.
public enum WindowThirds {
    public static func firstTwoThirds(in area: CGRect) -> CGRect {
        CGRect(x: area.minX, y: area.minY, width: area.width * 2 / 3, height: area.height)
    }

    public static func lastThird(in area: CGRect) -> CGRect {
        let boundary = area.minX + area.width * 2 / 3
        return CGRect(x: boundary, y: area.minY, width: area.maxX - boundary, height: area.height)
    }
}
