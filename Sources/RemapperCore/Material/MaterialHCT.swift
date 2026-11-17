import Foundation

// HCT (hue, chroma, tone), CAM16 and Material tonal palettes: a Swift port of Google's reference algorithm.
//
// Source: material-color-utilities, TypeScript reference implementation, Apache 2.0
// (github.com/material-foundation/material-color-utilities, main at commit f242efc, 2026-11-16, read 2026-11-18):
//   utils/color_utils.ts, utils/math_utils.ts   sRGB, XYZ and L* conversions
//   hct/viewing_conditions.ts, hct/cam16.ts      CAM16 under the default viewing conditions
//   hct/hct_solver.ts                            finding the sRGB colour for a hue, chroma and tone
//   palettes/tonal_palette.ts                    a hue and chroma at any tone
//   contrast/contrast.ts                         contrast ratios worked in tone
// Every constant below is copied from those files; the structure follows them function for function so a reader can
// check the port side by side. Only what the scheme generator needs is ported (no key colours, no quantiser).

// MARK: - Colour utilities (color_utils.ts, math_utils.ts)

enum MaterialMaths {
    static func signum(_ x: Double) -> Double { x < 0 ? -1 : (x == 0 ? 0 : 1) }
    static func lerp(_ start: Double, _ stop: Double, _ amount: Double) -> Double { (1 - amount) * start + amount * stop }
    static func clamp(_ lo: Double, _ hi: Double, _ x: Double) -> Double { x < lo ? lo : (x > hi ? hi : x) }

    static func sanitizeDegrees(_ degrees: Double) -> Double {
        let d = degrees.truncatingRemainder(dividingBy: 360)
        return d < 0 ? d + 360 : d
    }

    static func multiply(_ row: [Double], _ m: [[Double]]) -> [Double] {
        [row[0] * m[0][0] + row[1] * m[0][1] + row[2] * m[0][2],
         row[0] * m[1][0] + row[1] * m[1][1] + row[2] * m[1][2],
         row[0] * m[2][0] + row[1] * m[2][1] + row[2] * m[2][2]]
    }

    static let srgbToXyz: [[Double]] = [
        [0.41233895, 0.35762064, 0.18051042],
        [0.2126, 0.7152, 0.0722],
        [0.01932141, 0.11916382, 0.95034478],
    ]
    static let xyzToSrgb: [[Double]] = [
        [3.2413774792388685, -1.5376652402851851, -0.49885366846268053],
        [-0.9691452513005321, 1.8758853451067872, 0.04156585616912061],
        [0.05562093689691305, -0.20395524564742123, 1.0571799111220335],
    ]
    static let whitePointD65: [Double] = [95.047, 100.0, 108.883]

    /// An sRGB channel, 0...255, to linear RGB, 0...100.
    static func linearized(_ component: Int) -> Double {
        let n = Double(component) / 255
        return n <= 0.040449936 ? n / 12.92 * 100 : pow((n + 0.055) / 1.055, 2.4) * 100
    }

    /// Linear RGB, 0...100, to an sRGB channel, 0...255.
    static func delinearized(_ component: Double) -> Int {
        let n = component / 100
        let d = n <= 0.0031308 ? n * 12.92 : 1.055 * pow(n, 1 / 2.4) - 0.055
        return min(255, max(0, Int((d * 255).rounded())))
    }

    static func argb(r: Int, g: Int, b: Int) -> UInt32 { 0xFF00_0000 | UInt32(r & 255) << 16 | UInt32(g & 255) << 8 | UInt32(b & 255) }
    static func argb(linrgb: [Double]) -> UInt32 { argb(r: delinearized(linrgb[0]), g: delinearized(linrgb[1]), b: delinearized(linrgb[2])) }
    static func red(_ argb: UInt32) -> Int { Int((argb >> 16) & 255) }
    static func green(_ argb: UInt32) -> Int { Int((argb >> 8) & 255) }
    static func blue(_ argb: UInt32) -> Int { Int(argb & 255) }

    static func argb(x: Double, y: Double, z: Double) -> UInt32 {
        let m = xyzToSrgb
        return argb(linrgb: [m[0][0] * x + m[0][1] * y + m[0][2] * z,
                             m[1][0] * x + m[1][1] * y + m[1][2] * z,
                             m[2][0] * x + m[2][1] * y + m[2][2] * z])
    }

    static func xyz(_ argb: UInt32) -> [Double] {
        multiply([linearized(red(argb)), linearized(green(argb)), linearized(blue(argb))], srgbToXyz)
    }

    static func labF(_ t: Double) -> Double {
        let e = 216.0 / 24389.0, kappa = 24389.0 / 27.0
        return t > e ? pow(t, 1.0 / 3.0) : (kappa * t + 16) / 116
    }

    static func labInvf(_ ft: Double) -> Double {
        let e = 216.0 / 24389.0, kappa = 24389.0 / 27.0
        let ft3 = ft * ft * ft
        return ft3 > e ? ft3 : (116 * ft - 16) / kappa
    }

    static func yFromLstar(_ lstar: Double) -> Double { 100 * labInvf((lstar + 16) / 116) }
    static func lstarFromY(_ y: Double) -> Double { labF(y / 100) * 116 - 16 }
    static func lstar(_ argb: UInt32) -> Double { 116 * labF(xyz(argb)[1] / 100) - 16 }

    static func argbFromLstar(_ lstar: Double) -> UInt32 {
        let c = delinearized(yFromLstar(lstar))
        return argb(r: c, g: c, b: c)
    }
}

// MARK: - Viewing conditions (viewing_conditions.ts)

/// CAM16 viewing conditions. Material only uses the defaults: D65, an adapting luminance of 200/pi times the Y of
/// L* 50, a mid-grey background (L* 50), average surround, illuminant not discounted.
struct MaterialViewingConditions: Sendable {
    let n: Double, aw: Double, nbb: Double, ncb: Double, c: Double, nc: Double
    let rgbD: [Double], fl: Double, fLRoot: Double, z: Double

    static let standard = MaterialViewingConditions()

    private init() {
        let whitePoint = MaterialMaths.whitePointD65
        let adaptingLuminance = (200.0 / Double.pi) * MaterialMaths.yFromLstar(50) / 100
        let backgroundLstar = 50.0, surround = 2.0
        let xyz = whitePoint
        let rW = xyz[0] * 0.401288 + xyz[1] * 0.650173 + xyz[2] * -0.051461
        let gW = xyz[0] * -0.250268 + xyz[1] * 1.204414 + xyz[2] * 0.045854
        let bW = xyz[0] * -0.002079 + xyz[1] * 0.048952 + xyz[2] * 0.953127
        let f = 0.8 + surround / 10
        let c = f >= 0.9 ? MaterialMaths.lerp(0.59, 0.69, (f - 0.9) * 10) : MaterialMaths.lerp(0.525, 0.59, (f - 0.8) * 10)
        var d = f * (1 - (1 / 3.6) * exp((-adaptingLuminance - 42) / 92))
        d = d > 1 ? 1 : (d < 0 ? 0 : d)
        let rgbD = [d * (100 / rW) + 1 - d, d * (100 / gW) + 1 - d, d * (100 / bW) + 1 - d]
        let k = 1 / (5 * adaptingLuminance + 1)
        let k4 = k * k * k * k
        let k4F = 1 - k4
        let fl = k4 * adaptingLuminance + 0.1 * k4F * k4F * cbrt(5 * adaptingLuminance)
        let n = MaterialMaths.yFromLstar(backgroundLstar) / whitePoint[1]
        let z = 1.48 + n.squareRoot()
        let nbb = 0.725 / pow(n, 0.2)
        let factors = [pow(fl * rgbD[0] * rW / 100, 0.42), pow(fl * rgbD[1] * gW / 100, 0.42), pow(fl * rgbD[2] * bW / 100, 0.42)]
        let rgbA = factors.map { 400 * $0 / ($0 + 27.13) }
        let aw = (2 * rgbA[0] + rgbA[1] + 0.05 * rgbA[2]) * nbb
        self.n = n; self.aw = aw; self.nbb = nbb; self.ncb = nbb; self.c = c; self.nc = f
        self.rgbD = rgbD; self.fl = fl; self.fLRoot = pow(fl, 0.25); self.z = z
    }
}

// MARK: - CAM16 (cam16.ts, Cam16.fromIntInViewingConditions)

/// The CAM16 hue and chroma of an sRGB colour, which with L* make up HCT.
enum MaterialCam16 {
    static func hueAndChroma(_ argb: UInt32) -> (hue: Double, chroma: Double) {
        let vc = MaterialViewingConditions.standard
        let redL = MaterialMaths.linearized(MaterialMaths.red(argb))
        let greenL = MaterialMaths.linearized(MaterialMaths.green(argb))
        let blueL = MaterialMaths.linearized(MaterialMaths.blue(argb))
        let x = 0.41233895 * redL + 0.35762064 * greenL + 0.18051042 * blueL
        let y = 0.2126 * redL + 0.7152 * greenL + 0.0722 * blueL
        let z = 0.01932141 * redL + 0.11916382 * greenL + 0.95034478 * blueL
        let rC = 0.401288 * x + 0.650173 * y - 0.051461 * z
        let gC = -0.250268 * x + 1.204414 * y + 0.045854 * z
        let bC = -0.002079 * x + 0.048952 * y + 0.953127 * z
        let rD = vc.rgbD[0] * rC, gD = vc.rgbD[1] * gC, bD = vc.rgbD[2] * bC
        let rAF = pow(vc.fl * abs(rD) / 100, 0.42)
        let gAF = pow(vc.fl * abs(gD) / 100, 0.42)
        let bAF = pow(vc.fl * abs(bD) / 100, 0.42)
        let rA = MaterialMaths.signum(rD) * 400 * rAF / (rAF + 27.13)
        let gA = MaterialMaths.signum(gD) * 400 * gAF / (gAF + 27.13)
        let bA = MaterialMaths.signum(bD) * 400 * bAF / (bAF + 27.13)
        let a = (11 * rA + -12 * gA + bA) / 11
        let b = (rA + gA - 2 * bA) / 9
        let u = (20 * rA + 20 * gA + 21 * bA) / 20
        let p2 = (40 * rA + 20 * gA + bA) / 20
        let hue = MaterialMaths.sanitizeDegrees(atan2(b, a) * 180 / Double.pi)
        let ac = p2 * vc.nbb
        let j = 100 * pow(ac / vc.aw, vc.c * vc.z)
        let huePrime = hue < 20.14 ? hue + 360 : hue
        let eHue = 0.25 * (cos(huePrime * Double.pi / 180 + 2) + 3.8)
        let p1 = (50000.0 / 13.0) * eHue * vc.nc * vc.ncb
        let t = p1 * (a * a + b * b).squareRoot() / (u + 0.305)
        let alpha = pow(t, 0.9) * pow(1.64 - pow(0.29, vc.n), 0.73)
        return (hue, alpha * (j / 100).squareRoot())
    }
}

// MARK: - HCT solver (hct_solver.ts)

/// Finds the sRGB colour with a given HCT hue, chroma and tone, lowering chroma when the gamut cannot reach it.
enum MaterialHctSolver {
    static let scaledDiscountFromLinrgb: [[Double]] = [
        [0.001200833568784504, 0.002389694492170889, 0.0002795742885861124],
        [0.0005891086651375999, 0.0029785502573438758, 0.0003270666104008398],
        [0.00010146692491640572, 0.0005364214359186694, 0.0032979401770712076],
    ]
    static let linrgbFromScaledDiscount: [[Double]] = [
        [1373.2198709594231, -1100.4251190754821, -7.278681089101213],
        [-271.815969077903, 559.6580465940733, -32.46047482791194],
        [1.9622899599665666, -57.173814538844006, 308.7233197812385],
    ]
    static let yFromLinrgb: [Double] = [0.2126, 0.7152, 0.0722]

    /// The linear RGB value (0...100) of each 8-bit sRGB step boundary, so bisection lands on representable colours.
    /// Computed exactly as hct_solver.ts's CRITICAL_PLANES table: linearized(i + 0.5) for i in 0..<255.
    static let criticalPlanes: [Double] = (0..<255).map { i in
        let n = (Double(i) + 0.5) / 255
        return n <= 0.040449936 ? n / 12.92 * 100 : pow((n + 0.055) / 1.055, 2.4) * 100
    }

    static func sanitizeRadians(_ angle: Double) -> Double { (angle + Double.pi * 8).truncatingRemainder(dividingBy: Double.pi * 2) }

    static func trueDelinearized(_ component: Double) -> Double {
        let n = component / 100
        let d = n <= 0.0031308 ? n * 12.92 : 1.055 * pow(n, 1 / 2.4) - 0.055
        return d * 255
    }

    static func chromaticAdaptation(_ component: Double) -> Double {
        let af = pow(abs(component), 0.42)
        return MaterialMaths.signum(component) * 400 * af / (af + 27.13)
    }

    static func hueOf(_ linrgb: [Double]) -> Double {
        let sd = MaterialMaths.multiply(linrgb, scaledDiscountFromLinrgb)
        let rA = chromaticAdaptation(sd[0]), gA = chromaticAdaptation(sd[1]), bA = chromaticAdaptation(sd[2])
        let a = (11 * rA + -12 * gA + bA) / 11
        let b = (rA + gA - 2 * bA) / 9
        return atan2(b, a)
    }

    static func areInCyclicOrder(_ a: Double, _ b: Double, _ c: Double) -> Bool {
        sanitizeRadians(b - a) < sanitizeRadians(c - a)
    }

    static func intercept(_ source: Double, _ mid: Double, _ target: Double) -> Double { (mid - source) / (target - source) }

    static func lerpPoint(_ s: [Double], _ t: Double, _ e: [Double]) -> [Double] {
        [s[0] + (e[0] - s[0]) * t, s[1] + (e[1] - s[1]) * t, s[2] + (e[2] - s[2]) * t]
    }

    static func setCoordinate(_ source: [Double], _ coordinate: Double, _ target: [Double], _ axis: Int) -> [Double] {
        lerpPoint(source, intercept(source[axis], coordinate, target[axis]), target)
    }

    static func isBounded(_ x: Double) -> Bool { 0 <= x && x <= 100 }

    /// The nth corner of the plane of constant Y where it cuts the RGB cube, or [-1, -1, -1] when it misses.
    static func nthVertex(_ y: Double, _ n: Int) -> [Double] {
        let kR = yFromLinrgb[0], kG = yFromLinrgb[1], kB = yFromLinrgb[2]
        let coordA: Double = n % 4 <= 1 ? 0 : 100
        let coordB: Double = n % 2 == 0 ? 0 : 100
        if n < 4 {
            let r = (y - coordA * kG - coordB * kB) / kR
            return isBounded(r) ? [r, coordA, coordB] : [-1, -1, -1]
        } else if n < 8 {
            let g = (y - coordB * kR - coordA * kB) / kG
            return isBounded(g) ? [coordB, g, coordA] : [-1, -1, -1]
        } else {
            let b = (y - coordA * kR - coordB * kG) / kB
            return isBounded(b) ? [coordA, coordB, b] : [-1, -1, -1]
        }
    }

    static func bisectToSegment(_ y: Double, _ targetHue: Double) -> ([Double], [Double]) {
        var left: [Double] = [-1, -1, -1], right = left
        var leftHue = 0.0, rightHue = 0.0
        var initialized = false, uncut = true
        for n in 0..<12 {
            let mid = nthVertex(y, n)
            if mid[0] < 0 { continue }
            let midHue = hueOf(mid)
            if !initialized {
                left = mid; right = mid; leftHue = midHue; rightHue = midHue; initialized = true
                continue
            }
            if uncut || areInCyclicOrder(leftHue, midHue, rightHue) {
                uncut = false
                if areInCyclicOrder(leftHue, targetHue, midHue) {
                    right = mid; rightHue = midHue
                } else {
                    left = mid; leftHue = midHue
                }
            }
        }
        return (left, right)
    }

    static func midpoint(_ a: [Double], _ b: [Double]) -> [Double] { [(a[0] + b[0]) / 2, (a[1] + b[1]) / 2, (a[2] + b[2]) / 2] }
    static func criticalPlaneBelow(_ x: Double) -> Int { Int((x - 0.5).rounded(.down)) }
    static func criticalPlaneAbove(_ x: Double) -> Int { Int((x - 0.5).rounded(.up)) }

    static func bisectToLimit(_ y: Double, _ targetHue: Double) -> [Double] {
        var (left, right) = bisectToSegment(y, targetHue)
        var leftHue = hueOf(left)
        for axis in 0..<3 where left[axis] != right[axis] {
            var lPlane: Int, rPlane: Int
            if left[axis] < right[axis] {
                lPlane = criticalPlaneBelow(trueDelinearized(left[axis]))
                rPlane = criticalPlaneAbove(trueDelinearized(right[axis]))
            } else {
                lPlane = criticalPlaneAbove(trueDelinearized(left[axis]))
                rPlane = criticalPlaneBelow(trueDelinearized(right[axis]))
            }
            for _ in 0..<8 {
                if abs(rPlane - lPlane) <= 1 { break }
                let mPlane = Int((Double(lPlane + rPlane) / 2).rounded(.down))
                let mid = setCoordinate(left, criticalPlanes[mPlane], right, axis)
                let midHue = hueOf(mid)
                if areInCyclicOrder(leftHue, targetHue, midHue) {
                    right = mid; rPlane = mPlane
                } else {
                    left = mid; leftHue = midHue; lPlane = mPlane
                }
            }
        }
        return midpoint(left, right)
    }

    static func inverseChromaticAdaptation(_ adapted: Double) -> Double {
        let adaptedAbs = abs(adapted)
        let base = max(0, 27.13 * adaptedAbs / (400 - adaptedAbs))
        return MaterialMaths.signum(adapted) * pow(base, 1 / 0.42)
    }

    /// Newton's method on J for the exact colour; 0 when it falls outside sRGB.
    static func findResultByJ(_ hueRadians: Double, _ chroma: Double, _ y: Double) -> UInt32 {
        var j = y.squareRoot() * 11
        let vc = MaterialViewingConditions.standard
        let tInnerCoeff = 1 / pow(1.64 - pow(0.29, vc.n), 0.73)
        let eHue = 0.25 * (cos(hueRadians + 2) + 3.8)
        let p1 = eHue * (50000.0 / 13.0) * vc.nc * vc.ncb
        let hSin = sin(hueRadians), hCos = cos(hueRadians)
        for iterationRound in 0..<5 {
            let jNormalized = j / 100
            let alpha = chroma == 0 || j == 0 ? 0 : chroma / jNormalized.squareRoot()
            let t = pow(alpha * tInnerCoeff, 1 / 0.9)
            let ac = vc.aw * pow(jNormalized, 1 / vc.c / vc.z)
            let p2 = ac / vc.nbb
            let gamma = 23 * (p2 + 0.305) * t / (23 * p1 + 11 * t * hCos + 108 * t * hSin)
            let a = gamma * hCos, b = gamma * hSin
            let rA = (460 * p2 + 451 * a + 288 * b) / 1403
            let gA = (460 * p2 - 891 * a - 261 * b) / 1403
            let bA = (460 * p2 - 220 * a - 6300 * b) / 1403
            let linrgb = MaterialMaths.multiply([inverseChromaticAdaptation(rA), inverseChromaticAdaptation(gA),
                                                 inverseChromaticAdaptation(bA)], linrgbFromScaledDiscount)
            if linrgb[0] < 0 || linrgb[1] < 0 || linrgb[2] < 0 { return 0 }
            let fnj = yFromLinrgb[0] * linrgb[0] + yFromLinrgb[1] * linrgb[1] + yFromLinrgb[2] * linrgb[2]
            if fnj <= 0 { return 0 }
            if iterationRound == 4 || abs(fnj - y) < 0.002 {
                if linrgb[0] > 100.01 || linrgb[1] > 100.01 || linrgb[2] > 100.01 { return 0 }
                return MaterialMaths.argb(linrgb: linrgb)
            }
            j -= (fnj - y) * j / (2 * fnj)
        }
        return 0
    }

    static func solveToArgb(hue: Double, chroma: Double, tone: Double) -> UInt32 {
        if chroma < 0.0001 || tone < 0.0001 || tone > 99.9999 { return MaterialMaths.argbFromLstar(tone) }
        let hueRadians = MaterialMaths.sanitizeDegrees(hue) / 180 * Double.pi
        let y = MaterialMaths.yFromLstar(tone)
        let exact = findResultByJ(hueRadians, chroma, y)
        if exact != 0 { return exact }
        return MaterialMaths.argb(linrgb: bisectToLimit(y, hueRadians))
    }
}

// MARK: - HCT and tonal palettes (hct.ts, tonal_palette.ts)

/// A colour as Material sees it: CAM16 hue and chroma, and L* as tone.
struct MaterialHct: Equatable, Sendable {
    let hue: Double, chroma: Double, tone: Double

    init(argb: UInt32) {
        let cam = MaterialCam16.hueAndChroma(argb)
        hue = cam.hue; chroma = cam.chroma; tone = MaterialMaths.lstar(argb)
    }
}

/// Every tone of one hue at one chroma (chroma is lowered where sRGB cannot reach it at that tone).
struct MaterialTonalPalette: Equatable, Sendable {
    let hue: Double, chroma: Double

    func argb(tone: Double) -> UInt32 { MaterialHctSolver.solveToArgb(hue: hue, chroma: chroma, tone: tone) }
}

// MARK: - Contrast in tone (contrast.ts)

/// Contrast ratios worked from tone (L*), as the scheme rules use them.
enum MaterialToneContrast {
    static func ratio(_ toneA: Double, _ toneB: Double) -> Double {
        ratioOfYs(MaterialMaths.yFromLstar(MaterialMaths.clamp(0, 100, toneA)), MaterialMaths.yFromLstar(MaterialMaths.clamp(0, 100, toneB)))
    }

    static func ratioOfYs(_ y1: Double, _ y2: Double) -> Double {
        let lighter = max(y1, y2), darker = lighter == y2 ? y1 : y2
        return (lighter + 5) / (darker + 5)
    }

    /// The tone at least `ratio` lighter than `tone`, or -1 when none exists.
    static func lighter(_ tone: Double, _ ratio: Double) -> Double {
        if tone < 0 || tone > 100 { return -1 }
        let darkY = MaterialMaths.yFromLstar(tone)
        let lightY = ratio * (darkY + 5) - 5
        let real = ratioOfYs(lightY, darkY)
        if real < ratio && abs(real - ratio) > 0.04 { return -1 }
        let answer = MaterialMaths.lstarFromY(lightY) + 0.4
        return answer < 0 || answer > 100 ? -1 : answer
    }

    /// The tone at least `ratio` darker than `tone`, or -1 when none exists.
    static func darker(_ tone: Double, _ ratio: Double) -> Double {
        if tone < 0 || tone > 100 { return -1 }
        let lightY = MaterialMaths.yFromLstar(tone)
        let darkY = (lightY + 5) / ratio - 5
        let real = ratioOfYs(lightY, darkY)
        if real < ratio && abs(real - ratio) > 0.04 { return -1 }
        let answer = MaterialMaths.lstarFromY(darkY) - 0.4
        return answer < 0 || answer > 100 ? -1 : answer
    }

    static func lighterUnsafe(_ tone: Double, _ ratio: Double) -> Double { let t = lighter(tone, ratio); return t < 0 ? 100 : t }
    static func darkerUnsafe(_ tone: Double, _ ratio: Double) -> Double { let t = darker(tone, ratio); return t < 0 ? 0 : t }
}
