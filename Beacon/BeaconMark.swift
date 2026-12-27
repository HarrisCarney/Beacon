import SwiftUI

/// Beacon's logo: the desk display seen from the front, a ball with a flat base
/// and a round screen.
struct BeaconMark: Shape {
    var showsDot = false

    func path(in rect: CGRect) -> Path {
        let side = min(rect.width, rect.height)
        let origin = CGPoint(x: rect.midX - side / 2, y: rect.midY - side / 2)
        func circle(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat) -> CGRect {
            CGRect(x: origin.x + (x - r) * side, y: origin.y + (y - r) * side,
                   width: 2 * r * side, height: 2 * r * side)
        }
        let ball = Path(ellipseIn: circle(0.5, 0.5, 0.48))
        let aboveBase = Path(CGRect(x: origin.x, y: origin.y, width: side, height: 0.9 * side))
        let screen = Path(ellipseIn: circle(0.5, 0.44, 0.27))
        var mark = ball.intersection(aboveBase).subtracting(screen)
        if showsDot { mark.addPath(Path(ellipseIn: circle(0.5, 0.44, 0.14))) }
        return mark
    }
}

extension BeaconStatus {
    /// Follows the menu bar's color, except during a call, when it turns red.
    var menuBarImage: NSImage {
        let onCall = if case .onCall = self { true } else { false }
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: true) { rect in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            let mark = BeaconMark(showsDot: onCall).path(in: rect.insetBy(dx: 1.5, dy: 1.5))
            context.setAlpha(self == .paused ? 0.4 : 1)
            context.setFillColor(onCall ? NSColor(Style.live).cgColor : NSColor.black.cgColor)
            context.addPath(mark.cgPath)
            context.fillPath()
            return true
        }
        image.isTemplate = !onCall
        image.accessibilityDescription = "Beacon, \(title)"
        return image
    }

    var title: String {
        switch self {
        case .paused: return "Paused"
        case .idle: return "Not on a call"
        case .onCall: return "On a call"
        }
    }
}
