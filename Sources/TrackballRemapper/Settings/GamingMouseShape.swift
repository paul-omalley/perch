import SwiftUI

/// A drawing of a symmetrical gaming mouse from above (two main buttons, a wheel, two side
/// buttons on the left), in a 0...1 box about half as wide as it is tall. Used where there is
/// no product picture. Original artwork, not Logitech's.
struct GamingMouseBody: Shape {
    func path(in rect: CGRect) -> Path {
        func p(_ x: Double, _ y: Double) -> CGPoint {
            CGPoint(x: rect.minX + x * rect.width, y: rect.minY + y * rect.height)
        }
        var path = Path()
        path.move(to: p(0.50, 0.0))
        path.addCurve(to: p(0.90, 0.13), control1: p(0.72, 0.0), control2: p(0.86, 0.04))
        path.addCurve(to: p(0.96, 0.58), control1: p(0.95, 0.27), control2: p(0.98, 0.42))
        path.addCurve(to: p(0.50, 1.0), control1: p(0.94, 0.80), control2: p(0.76, 1.0))
        path.addCurve(to: p(0.04, 0.58), control1: p(0.24, 1.0), control2: p(0.06, 0.80))
        path.addCurve(to: p(0.10, 0.13), control1: p(0.02, 0.42), control2: p(0.05, 0.27))
        path.addCurve(to: p(0.50, 0.0), control1: p(0.14, 0.04), control2: p(0.28, 0.0))
        path.closeSubpath()
        return path
    }
}

struct GamingMouseIllustration: View {
    static let aspect = 0.52
    /// The text printed on the shell (the Superstrike's own name); none for a generic mouse.
    var label: String? = "PRO X2"

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width, h = geo.size.height
            ZStack {
                GamingMouseBody()
                    .fill(.black.opacity(0.28)).blur(radius: 20).offset(x: 8, y: 18)

                GamingMouseBody()
                    .fill(LinearGradient(colors: [Color(white: 0.30), Color(white: 0.12)],
                                         startPoint: .topLeading, endPoint: .bottomTrailing))
                GamingMouseBody()
                    .stroke(LinearGradient(colors: [.white.opacity(0.35), .white.opacity(0.05)],
                                           startPoint: .top, endPoint: .bottom), lineWidth: 1.5)

                // The two main buttons, with the seam between them.
                ForEach([false, true], id: \.self) { right in
                    plate(right: right, w: w, h: h)
                }
                Path { p in
                    p.move(to: CGPoint(x: w * 0.5, y: h * 0.01))
                    p.addLine(to: CGPoint(x: w * 0.5, y: h * 0.40))
                }
                .stroke(.black.opacity(0.65), lineWidth: 2)

                // Wheel.
                Capsule()
                    .fill(LinearGradient(colors: [Color(white: 0.45), Color(white: 0.16)], startPoint: .top, endPoint: .bottom))
                    .overlay(Capsule().stroke(.white.opacity(0.2), lineWidth: 1))
                    .frame(width: w * 0.085, height: h * 0.17)
                    .position(x: w * 0.5, y: h * 0.205)

                // Side buttons (forward above back), on the left flank.
                ForEach([0.34, 0.47], id: \.self) { y in
                    RoundedRectangle(cornerRadius: w * 0.02)
                        .fill(Color(white: 0.2))
                        .overlay(RoundedRectangle(cornerRadius: w * 0.02).stroke(.white.opacity(0.12), lineWidth: 1))
                        .frame(width: w * 0.07, height: h * 0.10)
                        .rotationEffect(.degrees(-6))
                        .position(x: w * 0.085, y: h * y)
                }

                if let label {
                    Text(label)
                        .font(.system(size: w * 0.075, weight: .semibold, design: .rounded))
                        .tracking(2)
                        .foregroundStyle(.white.opacity(0.22))
                        .position(x: w * 0.5, y: h * 0.74)
                }
            }
        }
        .aspectRatio(Self.aspect, contentMode: .fit)
    }

    private func plate(right: Bool, w: CGFloat, h: CGFloat) -> some View {
        let sign: CGFloat = right ? 1 : -1
        let mid = w * 0.5
        return Path { p in
            p.move(to: CGPoint(x: mid + sign * w * 0.01, y: h * 0.015))
            p.addCurve(to: CGPoint(x: mid + sign * w * 0.37, y: h * 0.14),
                       control1: CGPoint(x: mid + sign * w * 0.20, y: h * 0.01), control2: CGPoint(x: mid + sign * w * 0.33, y: h * 0.05))
            p.addCurve(to: CGPoint(x: mid + sign * w * 0.40, y: h * 0.40),
                       control1: CGPoint(x: mid + sign * w * 0.42, y: h * 0.24), control2: CGPoint(x: mid + sign * w * 0.42, y: h * 0.33))
            p.addLine(to: CGPoint(x: mid + sign * w * 0.01, y: h * 0.40))
            p.closeSubpath()
        }
        .fill(Color(white: 0.22))
        .overlay(
            Path { p in
                p.move(to: CGPoint(x: mid + sign * w * 0.01, y: h * 0.015))
                p.addCurve(to: CGPoint(x: mid + sign * w * 0.37, y: h * 0.14),
                           control1: CGPoint(x: mid + sign * w * 0.20, y: h * 0.01), control2: CGPoint(x: mid + sign * w * 0.33, y: h * 0.05))
            }
            .stroke(.white.opacity(0.16), lineWidth: 1)
        )
    }
}
