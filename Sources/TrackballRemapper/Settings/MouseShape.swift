import SwiftUI

/// A stylised, original drawing of the ELECOM IST Pro trackball, as seen from above
/// and slightly to the side, in a 0...1 box. It is deliberately not ELECOM's own
/// artwork. Control pins are placed over it using `ControlSpec.position`.
struct MouseBody: Shape {
    func path(in rect: CGRect) -> Path {
        func p(_ x: Double, _ y: Double) -> CGPoint {
            CGPoint(x: rect.minX + x * rect.width, y: rect.minY + y * rect.height)
        }
        var path = Path()
        path.move(to: p(0.27, 0.20))
        // top edge, across the buttons, to the top right
        path.addCurve(to: p(0.60, 0.07), control1: p(0.35, 0.10), control2: p(0.47, 0.06))
        path.addCurve(to: p(0.83, 0.095), control1: p(0.69, 0.07), control2: p(0.77, 0.07))
        // right flank, down to the heel of the hand
        path.addCurve(to: p(0.945, 0.50), control1: p(0.90, 0.19), control2: p(0.94, 0.33))
        path.addCurve(to: p(0.85, 0.85), control1: p(0.955, 0.65), control2: p(0.93, 0.78))
        // bottom
        path.addCurve(to: p(0.55, 0.985), control1: p(0.77, 0.93), control2: p(0.66, 0.985))
        path.addCurve(to: p(0.32, 0.90), control1: p(0.44, 0.985), control2: p(0.37, 0.95))
        // left flank, cradling the ball
        path.addCurve(to: p(0.09, 0.74), control1: p(0.23, 0.86), control2: p(0.13, 0.81))
        path.addCurve(to: p(0.015, 0.50), control1: p(0.04, 0.68), control2: p(0.005, 0.60))
        path.addCurve(to: p(0.06, 0.34), control1: p(0.005, 0.44), control2: p(0.02, 0.38))
        path.addCurve(to: p(0.27, 0.20), control1: p(0.11, 0.27), control2: p(0.19, 0.22))
        path.closeSubpath()
        return path
    }
}

struct MouseIllustration: View {
    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width, h = geo.size.height
            ZStack {
                // shadow on the desk
                MouseBody()
                    .fill(.black.opacity(0.28))
                    .blur(radius: 22)
                    .offset(x: 10, y: 22)

                // shell
                MouseBody()
                    .fill(LinearGradient(colors: [Color(white: 0.30), Color(white: 0.13)],
                                         startPoint: .topLeading, endPoint: .bottomTrailing))
                MouseBody()
                    .stroke(LinearGradient(colors: [.white.opacity(0.35), .white.opacity(0.05)],
                                           startPoint: .top, endPoint: .bottom), lineWidth: 1.5)

                // main button plates and the seam between them
                buttonPlates(w: w, h: h)
                Path { p in
                    p.move(to: CGPoint(x: w * 0.60, y: h * 0.082))
                    p.addLine(to: CGPoint(x: w * 0.595, y: h * 0.14))
                }
                .stroke(.black.opacity(0.6), lineWidth: 2)

                // thumb-side buttons (4 and 5)
                RoundedRectangle(cornerRadius: w * 0.04)
                    .fill(Color(white: 0.20))
                    .overlay(RoundedRectangle(cornerRadius: w * 0.04).stroke(.white.opacity(0.10), lineWidth: 1))
                    .frame(width: w * 0.20, height: h * 0.20)
                    .rotationEffect(.degrees(-14))
                    .position(x: w * 0.31, y: h * 0.255)

                // trackball in its socket
                ball(w: w, h: h)

                // scroll wheel
                Capsule()
                    .fill(LinearGradient(colors: [Color(white: 0.42), Color(white: 0.16)],
                                         startPoint: .top, endPoint: .bottom))
                    .overlay(Capsule().stroke(.white.opacity(0.18), lineWidth: 1))
                    .frame(width: w * 0.075, height: h * 0.15)
                    .position(x: w * 0.59, y: h * 0.262)

                // lower thumb buttons (6 and 7)
                RoundedRectangle(cornerRadius: w * 0.03)
                    .fill(Color(white: 0.18))
                    .overlay(RoundedRectangle(cornerRadius: w * 0.03).stroke(.white.opacity(0.10), lineWidth: 1))
                    .frame(width: w * 0.085, height: h * 0.185)
                    .rotationEffect(.degrees(8))
                    .position(x: w * 0.375, y: h * 0.548)

                // logo plate
                Text("ELECOM")
                    .font(.system(size: w * 0.045, weight: .semibold, design: .rounded))
                    .tracking(2)
                    .foregroundStyle(.white.opacity(0.22))
                    .position(x: w * 0.60, y: h * 0.77)
            }
        }
        .aspectRatio(0.69, contentMode: .fit)
    }

    private func buttonPlates(w: CGFloat, h: CGFloat) -> some View {
        ZStack {
            // left main button (1)
            Path { p in
                p.move(to: CGPoint(x: w * 0.30, y: h * 0.205))
                p.addCurve(to: CGPoint(x: w * 0.575, y: h * 0.088),
                           control1: CGPoint(x: w * 0.38, y: h * 0.125), control2: CGPoint(x: w * 0.47, y: h * 0.09))
                p.addLine(to: CGPoint(x: w * 0.560, y: h * 0.300))
                p.addQuadCurve(to: CGPoint(x: w * 0.500, y: h * 0.330), control: CGPoint(x: w * 0.555, y: h * 0.335))
                p.addLine(to: CGPoint(x: w * 0.400, y: h * 0.330))
                p.addQuadCurve(to: CGPoint(x: w * 0.345, y: h * 0.290), control: CGPoint(x: w * 0.355, y: h * 0.330))
                p.closeSubpath()
            }
            .fill(Color(white: 0.245))
            // right main button (2)
            Path { p in
                p.move(to: CGPoint(x: w * 0.625, y: h * 0.088))
                p.addCurve(to: CGPoint(x: w * 0.805, y: h * 0.108),
                           control1: CGPoint(x: w * 0.70, y: h * 0.078), control2: CGPoint(x: w * 0.765, y: h * 0.085))
                p.addCurve(to: CGPoint(x: w * 0.84, y: h * 0.285),
                           control1: CGPoint(x: w * 0.85, y: h * 0.165), control2: CGPoint(x: w * 0.865, y: h * 0.235))
                p.addQuadCurve(to: CGPoint(x: w * 0.77, y: h * 0.335), control: CGPoint(x: w * 0.83, y: h * 0.335))
                p.addLine(to: CGPoint(x: w * 0.665, y: h * 0.335))
                p.addQuadCurve(to: CGPoint(x: w * 0.620, y: h * 0.300), control: CGPoint(x: w * 0.625, y: h * 0.335))
                p.closeSubpath()
            }
            .fill(Color(white: 0.245))
        }
        .overlay(
            Path { p in   // soft top-light across the buttons
                p.move(to: CGPoint(x: w * 0.33, y: h * 0.16))
                p.addCurve(to: CGPoint(x: w * 0.80, y: h * 0.115),
                           control1: CGPoint(x: w * 0.45, y: h * 0.09), control2: CGPoint(x: w * 0.66, y: h * 0.075))
            }
            .stroke(.white.opacity(0.12), lineWidth: 2)
        )
    }

    private func ball(w: CGFloat, h: CGFloat) -> some View {
        let d = w * 0.34
        return ZStack {
            Circle()                                   // socket
                .fill(Color(white: 0.06))
                .frame(width: d * 1.18, height: d * 1.18)
                .overlay(Circle().stroke(.white.opacity(0.12), lineWidth: 1.5))
            Circle()                                   // the ball
                .fill(RadialGradient(colors: [Color(red: 0.86, green: 0.87, blue: 0.90),
                                              Color(red: 0.42, green: 0.43, blue: 0.48),
                                              Color(red: 0.18, green: 0.19, blue: 0.22)],
                                     center: UnitPoint(x: 0.32, y: 0.28), startRadius: 2, endRadius: d * 0.75))
                .frame(width: d, height: d)
            Circle()                                   // specular highlight
                .fill(.white.opacity(0.55))
                .frame(width: d * 0.16, height: d * 0.10)
                .blur(radius: 3)
                .offset(x: -d * 0.20, y: -d * 0.24)
        }
        .position(x: w * 0.205, y: h * 0.485)
    }
}
