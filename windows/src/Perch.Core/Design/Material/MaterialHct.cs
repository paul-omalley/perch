namespace Perch.Core.Design.Material;

// HCT (hue, chroma, tone), CAM16 and Material tonal palettes: C# port of Google's material-color-utilities 0.4.0
// matching Sources/RemapperCore/Material/MaterialHCT.swift function for function.

public static class MaterialMaths
{
    public static double Signum(double x) => x < 0 ? -1 : (x == 0 ? 0 : 1);
    public static double Lerp(double start, double stop, double amount) => (1 - amount) * start + amount * stop;
    public static double Clamp(double lo, double hi, double x) => x < lo ? lo : (x > hi ? hi : x);

    public static double SanitizeDegrees(double degrees)
    {
        var d = degrees % 360.0;
        return d < 0 ? d + 360.0 : d;
    }

    public static double[] Multiply(double[] row, double[][] m) => new[]
    {
        row[0] * m[0][0] + row[1] * m[0][1] + row[2] * m[0][2],
        row[0] * m[1][0] + row[1] * m[1][1] + row[2] * m[1][2],
        row[0] * m[2][0] + row[1] * m[2][1] + row[2] * m[2][2],
    };

    public static readonly double[][] SrgbToXyz =
    {
        new[] { 0.41233895, 0.35762064, 0.18051042 },
        new[] { 0.2126, 0.7152, 0.0722 },
        new[] { 0.01932141, 0.11916382, 0.95034478 },
    };

    public static readonly double[][] XyzToSrgb =
    {
        new[] { 3.2413774792388685, -1.5376652402851851, -0.49885366846268053 },
        new[] { -0.9691452513005321, 1.8758853451067872, 0.04156585616912061 },
        new[] { 0.05562093689691305, -0.20395524564742123, 1.0571799111220335 },
    };

    public static readonly double[] WhitePointD65 = { 95.047, 100.0, 108.883 };

    public static double Linearized(int component)
    {
        var n = component / 255.0;
        return n <= 0.040449936 ? n / 12.92 * 100.0 : Math.Pow((n + 0.055) / 1.055, 2.4) * 100.0;
    }

    public static int Delinearized(double component)
    {
        var n = component / 100.0;
        var d = n <= 0.0031308 ? n * 12.92 : 1.055 * Math.Pow(n, 1.0 / 2.4) - 0.055;
        return Math.Min(255, Math.Max(0, (int)Math.Round(d * 255.0, MidpointRounding.AwayFromZero)));
    }

    public static uint Argb(int r, int g, int b) => 0xFF00_0000u | ((uint)(r & 255) << 16) | ((uint)(g & 255) << 8) | (uint)(b & 255);
    public static uint Argb(double[] linrgb) => Argb(Delinearized(linrgb[0]), Delinearized(linrgb[1]), Delinearized(linrgb[2]));
    public static int Red(uint argb) => (int)((argb >> 16) & 255);
    public static int Green(uint argb) => (int)((argb >> 8) & 255);
    public static int Blue(uint argb) => (int)(argb & 255);

    public static double[] Xyz(uint argb) =>
        Multiply(new[] { Linearized(Red(argb)), Linearized(Green(argb)), Linearized(Blue(argb)) }, SrgbToXyz);

    public static double LabF(double t)
    {
        const double e = 216.0 / 24389.0, kappa = 24389.0 / 27.0;
        return t > e ? Math.Cbrt(t) : (kappa * t + 16.0) / 116.0;
    }

    public static double LabInvf(double ft)
    {
        const double e = 216.0 / 24389.0, kappa = 24389.0 / 27.0;
        var ft3 = ft * ft * ft;
        return ft3 > e ? ft3 : (116.0 * ft - 16.0) / kappa;
    }

    public static double YFromLstar(double lstar) => 100.0 * LabInvf((lstar + 16.0) / 116.0);
    public static double LstarFromY(double y) => LabF(y / 100.0) * 116.0 - 16.0;
    public static double Lstar(uint argb) => 116.0 * LabF(Xyz(argb)[1] / 100.0) - 16.0;

    public static uint ArgbFromLstar(double lstar)
    {
        var c = Delinearized(YFromLstar(lstar));
        return Argb(c, c, c);
    }

    public static uint ToArgb(this DesignColour c)
    {
        static int Byte(double v) => double.IsFinite(v) ? (int)Math.Round(Clamp(0, 1, v) * 255.0, MidpointRounding.AwayFromZero) : 0;
        return Argb(Byte(c.R), Byte(c.G), Byte(c.B));
    }
}

public sealed class MaterialViewingConditions
{
    public double N { get; }
    public double Aw { get; }
    public double Nbb { get; }
    public double Ncb { get; }
    public double C { get; }
    public double Nc { get; }
    public double[] RgbD { get; }
    public double Fl { get; }
    public double FlRoot { get; }
    public double Z { get; }

    public static readonly MaterialViewingConditions Standard = new();

    private MaterialViewingConditions()
    {
        var xyz = MaterialMaths.WhitePointD65;
        var adaptingLuminance = (200.0 / Math.PI) * MaterialMaths.YFromLstar(50.0) / 100.0;
        const double backgroundLstar = 50.0, surround = 2.0;
        var rW = xyz[0] * 0.401288 + xyz[1] * 0.650173 + xyz[2] * -0.051461;
        var gW = xyz[0] * -0.250268 + xyz[1] * 1.204414 + xyz[2] * 0.045854;
        var bW = xyz[0] * -0.002079 + xyz[1] * 0.048952 + xyz[2] * 0.953127;
        var f = 0.8 + surround / 10.0;
        var c = f >= 0.9 ? MaterialMaths.Lerp(0.59, 0.69, (f - 0.9) * 10.0) : MaterialMaths.Lerp(0.525, 0.59, (f - 0.8) * 10.0);
        var d = Math.Clamp(f * (1.0 - (1.0 / 3.6) * Math.Exp((-adaptingLuminance - 42.0) / 92.0)), 0.0, 1.0);
        var rgbD = new[] { d * (100.0 / rW) + 1.0 - d, d * (100.0 / gW) + 1.0 - d, d * (100.0 / bW) + 1.0 - d };
        var k = 1.0 / (5.0 * adaptingLuminance + 1.0);
        var k4 = k * k * k * k;
        var k4F = 1.0 - k4;
        var fl = k4 * adaptingLuminance + 0.1 * k4F * k4F * Math.Cbrt(5.0 * adaptingLuminance);
        var n = MaterialMaths.YFromLstar(backgroundLstar) / xyz[1];
        var z = 1.48 + Math.Sqrt(n);
        var nbb = 0.725 / Math.Pow(n, 0.2);
        var f0 = Math.Pow(fl * rgbD[0] * rW / 100.0, 0.42);
        var f1 = Math.Pow(fl * rgbD[1] * gW / 100.0, 0.42);
        var f2 = Math.Pow(fl * rgbD[2] * bW / 100.0, 0.42);
        var a0 = 400.0 * f0 / (f0 + 27.13);
        var a1 = 400.0 * f1 / (f1 + 27.13);
        var a2 = 400.0 * f2 / (f2 + 27.13);
        var aw = (2.0 * a0 + a1 + 0.05 * a2) * nbb;
        N = n; Aw = aw; Nbb = nbb; Ncb = nbb; C = c; Nc = f;
        RgbD = rgbD; Fl = fl; FlRoot = Math.Pow(fl, 0.25); Z = z;
    }
}

public static class MaterialCam16
{
    public static (double Hue, double Chroma) HueAndChroma(uint argb)
    {
        var vc = MaterialViewingConditions.Standard;
        var redL = MaterialMaths.Linearized(MaterialMaths.Red(argb));
        var greenL = MaterialMaths.Linearized(MaterialMaths.Green(argb));
        var blueL = MaterialMaths.Linearized(MaterialMaths.Blue(argb));
        var x = 0.41233895 * redL + 0.35762064 * greenL + 0.18051042 * blueL;
        var y = 0.2126 * redL + 0.7152 * greenL + 0.0722 * blueL;
        var z = 0.01932141 * redL + 0.11916382 * greenL + 0.95034478 * blueL;
        var rC = 0.401288 * x + 0.650173 * y - 0.051461 * z;
        var gC = -0.250268 * x + 1.204414 * y + 0.045854 * z;
        var bC = -0.002079 * x + 0.048952 * y + 0.953127 * z;
        var rD = vc.RgbD[0] * rC;
        var gD = vc.RgbD[1] * gC;
        var bD = vc.RgbD[2] * bC;
        var rAF = Math.Pow(vc.Fl * Math.Abs(rD) / 100.0, 0.42);
        var gAF = Math.Pow(vc.Fl * Math.Abs(gD) / 100.0, 0.42);
        var bAF = Math.Pow(vc.Fl * Math.Abs(bD) / 100.0, 0.42);
        var rA = MaterialMaths.Signum(rD) * 400.0 * rAF / (rAF + 27.13);
        var gA = MaterialMaths.Signum(gD) * 400.0 * gAF / (gAF + 27.13);
        var bA = MaterialMaths.Signum(bD) * 400.0 * bAF / (bAF + 27.13);
        var a = (11.0 * rA + -12.0 * gA + bA) / 11.0;
        var b = (rA + gA - 2.0 * bA) / 9.0;
        var u = (20.0 * rA + 20.0 * gA + 21.0 * bA) / 20.0;
        var p2 = (40.0 * rA + 20.0 * gA + bA) / 20.0;
        var hue = MaterialMaths.SanitizeDegrees(Math.Atan2(b, a) * 180.0 / Math.PI);
        var ac = p2 * vc.Nbb;
        var j = 100.0 * Math.Pow(ac / vc.Aw, vc.C * vc.Z);
        var huePrime = hue < 20.14 ? hue + 360.0 : hue;
        var eHue = 0.25 * (Math.Cos(huePrime * Math.PI / 180.0 + 2.0) + 3.8);
        var p1 = (50000.0 / 13.0) * eHue * vc.Nc * vc.Ncb;
        var t = p1 * Math.Sqrt(a * a + b * b) / (u + 0.305);
        var alpha = Math.Pow(t, 0.9) * Math.Pow(1.64 - Math.Pow(0.29, vc.N), 0.73);
        return (hue, alpha * Math.Sqrt(j / 100.0));
    }
}

public static class MaterialHctSolver
{
    private static readonly double[][] ScaledDiscountFromLinrgb =
    {
        new[] { 0.001200833568784504, 0.002389694492170889, 0.0002795742885861124 },
        new[] { 0.0005891086651375999, 0.0029785502573438758, 0.0003270666104008398 },
        new[] { 0.00010146692491640572, 0.0005364214359186694, 0.0032979401770712076 },
    };

    private static readonly double[][] LinrgbFromScaledDiscount =
    {
        new[] { 1373.2198709594231, -1100.4251190754821, -7.278681089101213 },
        new[] { -271.815969077903, 559.6580465940733, -32.46047482791194 },
        new[] { 1.9622899599665666, -57.173814538844006, 308.7233197812385 },
    };

    private static readonly double[] YFromLinrgb = { 0.2126, 0.7152, 0.0722 };

    private static readonly double[] CriticalPlanes = Enumerable.Range(0, 255).Select(i =>
    {
        var n = (i + 0.5) / 255.0;
        return n <= 0.040449936 ? n / 12.92 * 100.0 : Math.Pow((n + 0.055) / 1.055, 2.4) * 100.0;
    }).ToArray();

    private static double SanitizeRadians(double angle) => (angle + Math.PI * 8.0) % (Math.PI * 2.0);

    private static double TrueDelinearized(double component)
    {
        var n = component / 100.0;
        var d = n <= 0.0031308 ? n * 12.92 : 1.055 * Math.Pow(n, 1.0 / 2.4) - 0.055;
        return d * 255.0;
    }

    private static double ChromaticAdaptation(double component)
    {
        var af = Math.Pow(Math.Abs(component), 0.42);
        return MaterialMaths.Signum(component) * 400.0 * af / (af + 27.13);
    }

    private static double HueOf(double[] linrgb)
    {
        var sd = MaterialMaths.Multiply(linrgb, ScaledDiscountFromLinrgb);
        var rA = ChromaticAdaptation(sd[0]);
        var gA = ChromaticAdaptation(sd[1]);
        var bA = ChromaticAdaptation(sd[2]);
        var a = (11.0 * rA + -12.0 * gA + bA) / 11.0;
        var b = (rA + gA - 2.0 * bA) / 9.0;
        return Math.Atan2(b, a);
    }

    private static bool AreInCyclicOrder(double a, double b, double c) => SanitizeRadians(b - a) < SanitizeRadians(c - a);
    private static double Intercept(double source, double mid, double target) => (mid - source) / (target - source);
    private static double[] LerpPoint(double[] s, double t, double[] e) => new[] { s[0] + (e[0] - s[0]) * t, s[1] + (e[1] - s[1]) * t, s[2] + (e[2] - s[2]) * t };
    private static double[] SetCoordinate(double[] source, double coordinate, double[] target, int axis) => LerpPoint(source, Intercept(source[axis], coordinate, target[axis]), target);
    private static bool IsBounded(double x) => 0 <= x && x <= 100;

    private static double[] NthVertex(double y, int n)
    {
        double kR = YFromLinrgb[0], kG = YFromLinrgb[1], kB = YFromLinrgb[2];
        double coordA = n % 4 <= 1 ? 0 : 100;
        double coordB = n % 2 == 0 ? 0 : 100;
        if (n < 4)
        {
            var r = (y - coordA * kG - coordB * kB) / kR;
            return IsBounded(r) ? new[] { r, coordA, coordB } : new[] { -1.0, -1.0, -1.0 };
        }
        if (n < 8)
        {
            var g = (y - coordB * kR - coordA * kB) / kG;
            return IsBounded(g) ? new[] { coordB, g, coordA } : new[] { -1.0, -1.0, -1.0 };
        }
        var b = (y - coordA * kR - coordB * kG) / kB;
        return IsBounded(b) ? new[] { coordA, coordB, b } : new[] { -1.0, -1.0, -1.0 };
    }

    private static (double[] Left, double[] Right) BisectToSegment(double y, double targetHue)
    {
        double[] left = { -1, -1, -1 }, right = { -1, -1, -1 };
        double leftHue = 0, rightHue = 0;
        bool initialized = false, uncut = true;
        for (var n = 0; n < 12; n++)
        {
            var mid = NthVertex(y, n);
            if (mid[0] < 0) continue;
            var midHue = HueOf(mid);
            if (!initialized)
            {
                left = mid; right = mid; leftHue = midHue; rightHue = midHue; initialized = true;
                continue;
            }
            if (uncut || AreInCyclicOrder(leftHue, midHue, rightHue))
            {
                uncut = false;
                if (AreInCyclicOrder(leftHue, targetHue, midHue)) { right = mid; rightHue = midHue; }
                else { left = mid; leftHue = midHue; }
            }
        }
        return (left, right);
    }

    private static double[] Midpoint(double[] a, double[] b) => new[] { (a[0] + b[0]) / 2.0, (a[1] + b[1]) / 2.0, (a[2] + b[2]) / 2.0 };
    private static int CriticalPlaneBelow(double x) => (int)Math.Floor(x - 0.5);
    private static int CriticalPlaneAbove(double x) => (int)Math.Ceiling(x - 0.5);

    private static double[] BisectToLimit(double y, double targetHue)
    {
        var (left, right) = BisectToSegment(y, targetHue);
        var leftHue = HueOf(left);
        for (var axis = 0; axis < 3; axis++)
        {
            if (left[axis] == right[axis]) continue;
            int lPlane, rPlane;
            if (left[axis] < right[axis])
            {
                lPlane = CriticalPlaneBelow(TrueDelinearized(left[axis]));
                rPlane = CriticalPlaneAbove(TrueDelinearized(right[axis]));
            }
            else
            {
                lPlane = CriticalPlaneAbove(TrueDelinearized(left[axis]));
                rPlane = CriticalPlaneBelow(TrueDelinearized(right[axis]));
            }
            for (var i = 0; i < 8; i++)
            {
                if (Math.Abs(rPlane - lPlane) <= 1) break;
                var mPlane = (int)Math.Floor((lPlane + rPlane) / 2.0);
                var mid = SetCoordinate(left, CriticalPlanes[mPlane], right, axis);
                var midHue = HueOf(mid);
                if (AreInCyclicOrder(leftHue, targetHue, midHue)) { right = mid; rPlane = mPlane; }
                else { left = mid; leftHue = midHue; lPlane = mPlane; }
            }
        }
        return Midpoint(left, right);
    }

    private static double InverseChromaticAdaptation(double adapted)
    {
        var adaptedAbs = Math.Abs(adapted);
        var baseVal = Math.Max(0.0, 27.13 * adaptedAbs / (400.0 - adaptedAbs));
        return MaterialMaths.Signum(adapted) * Math.Pow(baseVal, 1.0 / 0.42);
    }

    private static uint FindResultByJ(double hueRadians, double chroma, double y)
    {
        var j = Math.Sqrt(y) * 11.0;
        var vc = MaterialViewingConditions.Standard;
        var tInnerCoeff = 1.0 / Math.Pow(1.64 - Math.Pow(0.29, vc.N), 0.73);
        var eHue = 0.25 * (Math.Cos(hueRadians + 2.0) + 3.8);
        var p1 = eHue * (50000.0 / 13.0) * vc.Nc * vc.Ncb;
        var hSin = Math.Sin(hueRadians);
        var hCos = Math.Cos(hueRadians);
        for (var round = 0; round < 5; round++)
        {
            var jNormalized = j / 100.0;
            var alpha = chroma == 0 || j == 0 ? 0 : chroma / Math.Sqrt(jNormalized);
            var t = Math.Pow(alpha * tInnerCoeff, 1.0 / 0.9);
            var ac = vc.Aw * Math.Pow(jNormalized, 1.0 / vc.C / vc.Z);
            var p2 = ac / vc.Nbb;
            var gamma = 23.0 * (p2 + 0.305) * t / (23.0 * p1 + 11.0 * t * hCos + 108.0 * t * hSin);
            var a = gamma * hCos;
            var b = gamma * hSin;
            var rA = (460.0 * p2 + 451.0 * a + 288.0 * b) / 1403.0;
            var gA = (460.0 * p2 - 891.0 * a - 261.0 * b) / 1403.0;
            var bA = (460.0 * p2 - 220.0 * a - 6300.0 * b) / 1403.0;
            var linrgb = MaterialMaths.Multiply(new[] { InverseChromaticAdaptation(rA), InverseChromaticAdaptation(gA), InverseChromaticAdaptation(bA) }, LinrgbFromScaledDiscount);
            if (linrgb[0] < 0 || linrgb[1] < 0 || linrgb[2] < 0) return 0;
            var fnj = YFromLinrgb[0] * linrgb[0] + YFromLinrgb[1] * linrgb[1] + YFromLinrgb[2] * linrgb[2];
            if (fnj <= 0) return 0;
            if (round == 4 || Math.Abs(fnj - y) < 0.002)
            {
                if (linrgb[0] > 100.01 || linrgb[1] > 100.01 || linrgb[2] > 100.01) return 0;
                return MaterialMaths.Argb(linrgb);
            }
            j -= (fnj - y) * j / (2.0 * fnj);
        }
        return 0;
    }

    public static uint SolveToArgb(double hue, double chroma, double tone)
    {
        if (chroma < 0.0001 || tone < 0.0001 || tone > 99.9999) return MaterialMaths.ArgbFromLstar(tone);
        var hueRadians = MaterialMaths.SanitizeDegrees(hue) / 180.0 * Math.PI;
        var y = MaterialMaths.YFromLstar(tone);
        var exact = FindResultByJ(hueRadians, chroma, y);
        if (exact != 0) return exact;
        return MaterialMaths.Argb(BisectToLimit(y, hueRadians));
    }
}

public readonly record struct MaterialHct(double Hue, double Chroma, double Tone)
{
    public static MaterialHct FromArgb(uint argb)
    {
        var (hue, chroma) = MaterialCam16.HueAndChroma(argb);
        return new MaterialHct(hue, chroma, MaterialMaths.Lstar(argb));
    }
}

public readonly record struct MaterialTonalPalette(double Hue, double Chroma)
{
    public uint Argb(double tone) => MaterialHctSolver.SolveToArgb(Hue, Chroma, tone);
}

public static class MaterialToneContrast
{
    public static double Ratio(double toneA, double toneB) =>
        RatioOfYs(MaterialMaths.YFromLstar(MaterialMaths.Clamp(0, 100, toneA)), MaterialMaths.YFromLstar(MaterialMaths.Clamp(0, 100, toneB)));

    public static double RatioOfYs(double y1, double y2)
    {
        var lighter = Math.Max(y1, y2);
        var darker = lighter == y2 ? y1 : y2;
        return (lighter + 5.0) / (darker + 5.0);
    }

    public static double Lighter(double tone, double ratio)
    {
        if (tone < 0 || tone > 100) return -1;
        var darkY = MaterialMaths.YFromLstar(tone);
        var lightY = ratio * (darkY + 5.0) - 5.0;
        var real = RatioOfYs(lightY, darkY);
        if (real < ratio && Math.Abs(real - ratio) > 0.04) return -1;
        var answer = MaterialMaths.LstarFromY(lightY) + 0.4;
        return answer < 0 || answer > 100 ? -1 : answer;
    }

    public static double Darker(double tone, double ratio)
    {
        if (tone < 0 || tone > 100) return -1;
        var lightY = MaterialMaths.YFromLstar(tone);
        var darkY = (lightY + 5.0) / ratio - 5.0;
        var real = RatioOfYs(lightY, darkY);
        if (real < ratio && Math.Abs(real - ratio) > 0.04) return -1;
        var answer = MaterialMaths.LstarFromY(darkY) - 0.4;
        return answer < 0 || answer > 100 ? -1 : answer;
    }

    public static double LighterUnsafe(double tone, double ratio) { var t = Lighter(tone, ratio); return t < 0 ? 100 : t; }
    public static double DarkerUnsafe(double tone, double ratio) { var t = Darker(tone, ratio); return t < 0 ? 0 : t; }
}
