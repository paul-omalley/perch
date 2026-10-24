using System.Globalization;
using System.Text;

namespace Perch.Keyboards.Core;

/// <summary>
/// The text form of a key action used in the golden vector file (<c>docs/fixtures/rmk/keyaction-golden.tsv</c>, one <c>name TAB hex</c> per line), the same names
/// the Rust crate uses: <c>Single(KeyWithModifier(A, LCtrl))</c>, <c>TapHold(Key(Hid(A)), Modifier(LShift), P(uni=-,flow=-,mode=-,hold=250,gap=-))</c>. Modifiers are joined
/// with <c>+</c> (<c>none</c> for no modifier); a profile names each field (<c>T</c> or <c>F</c> for the tri-state ones, <c>-</c> for the keyboard's default). Used by
/// the tests to build the value a vector names and compare its bytes, and to print a decoded value back.
/// </summary>
public static class RmkNotation
{
    private static readonly string[] ModNames = { "LCtrl", "LShift", "LAlt", "LGui", "RCtrl", "RShift", "RAlt", "RGui" };

    public static string Format(RmkKeyAction a) => a.Kind switch
    {
        RmkKeyActionKind.No => "No",
        RmkKeyActionKind.Transparent => "Transparent",
        RmkKeyActionKind.Single => $"Single({Format(a.Action!)})",
        RmkKeyActionKind.Tap => $"Tap({Format(a.Action!)})",
        RmkKeyActionKind.TapHold => $"TapHold({Format(a.Action!)}, {Format(a.Hold!)}, {FormatProfile(a.Profile)})",
        _ => $"Morse({a.MorseIndex})",
    };

    public static string FormatMods(byte mods)
    {
        var parts = Enumerable.Range(0, 8).Where(i => (mods & 1 << i) != 0).Select(i => ModNames[i]).ToList();
        return parts.Count == 0 ? "none" : string.Join("+", parts);
    }

    public static string FormatProfile(uint bits)
    {
        var p = new RmkProfile(bits);
        static string B(bool? v) => v is bool b ? (b ? "T" : "F") : "-";
        static string N(int? v) => v is int n ? n.ToString(CultureInfo.InvariantCulture) : "-";
        return $"P(uni={B(p.UnilateralTap)},flow={B(p.FlowTap)},mode={(p.Mode is { } m ? m.ToString() : "-")},hold={N(p.HoldMs)},gap={N(p.GapMs)})";
    }

    public static string HidName(byte value) => RmkTables.Hid.First(h => h.Value == value).Name;

    public static string Format(RmkAction a) => a.Kind switch
    {
        RmkActionKind.No => "No",
        RmkActionKind.Key => $"Key({FormatKey(a.Key)})",
        RmkActionKind.Modifier => $"Modifier({FormatMods(a.Mods)})",
        RmkActionKind.KeyWithModifier => $"KeyWithModifier({HidName(a.Hid)}, {FormatMods(a.Mods)})",
        RmkActionKind.LayerOnWithModifier => $"LayerOnWithModifier({a.Number}, {FormatMods(a.Mods)})",
        RmkActionKind.TriLayerLower => "TriLayerLower",
        RmkActionKind.TriLayerUpper => "TriLayerUpper",
        RmkActionKind.OneShotModifier => $"OneShotModifier({FormatMods(a.Mods)})",
        RmkActionKind.OneShotKey => $"OneShotKey({HidName(a.Hid)})",
        RmkActionKind.Light => $"Light({RmkTables.Light[a.Index]})",
        RmkActionKind.KeyboardControl => $"KeyboardControl({RmkTables.KeyboardControl[a.Index]})",
        RmkActionKind.Special => $"Special({(a.Index == RmkAction.SpecialGraveEscape ? "GraveEscape" : "Repeat")})",
        _ => $"{a.Kind}({a.Number})",
    };

    private static string FormatKey(RmkKey k) => k.Kind switch
    {
        RmkKeyKind.Hid => $"Hid({HidName((byte)k.Value)})",
        RmkKeyKind.Consumer => $"Consumer({RmkTables.Consumer.First(c => c.Value == k.Value).Name})",
        _ => $"SystemControl({RmkTables.System.First(c => c.Value == k.Value).Name})",
    };

    // ---- reading it back

    /// <summary>The key action a notation names, or null if it uses a name or shape this reader does not know.</summary>
    public static RmkKeyAction? Parse(string text)
    {
        try
        {
            var p = new Parser(text);
            var result = p.KeyAction();
            return p.AtEnd ? result : null;
        }
        catch (FormatException) { return null; }
        catch (InvalidOperationException) { return null; }
        catch (OverflowException) { return null; }
    }

    private sealed class Parser
    {
        private readonly string s;
        private int at;
        public Parser(string text) { s = text; }
        public bool AtEnd { get { Skip(); return at >= s.Length; } }

        private void Skip() { while (at < s.Length && s[at] == ' ') at++; }

        private string Word()
        {
            Skip();
            var start = at;
            while (at < s.Length && (char.IsLetterOrDigit(s[at]) || s[at] == '_')) at++;
            if (at == start) throw new FormatException("word");
            return s.Substring(start, at - start);
        }

        private void Expect(char c)
        {
            Skip();
            if (at >= s.Length || s[at] != c) throw new FormatException("expected " + c);
            at++;
        }

        private bool Peek(char c) { Skip(); return at < s.Length && s[at] == c; }

        private static uint Number(string w) =>
            w.StartsWith("0x", StringComparison.OrdinalIgnoreCase) ? uint.Parse(w.AsSpan(2), NumberStyles.HexNumber, CultureInfo.InvariantCulture) : uint.Parse(w, CultureInfo.InvariantCulture);

        private byte Mods()
        {
            byte bits = 0;
            while (true)
            {
                var w = Word();
                if (w != "none")
                {
                    var i = Array.IndexOf(ModNames, w);
                    if (i < 0) throw new FormatException("mod");
                    bits |= (byte)(1 << i);
                }
                if (!Peek('+')) return bits;
                at++;
            }
        }

        private uint Profile()
        {
            if (Word() != "P") throw new FormatException("profile");
            Expect('(');
            var close = s.IndexOf(')', at);
            if (close < 0) throw new FormatException("profile");
            var fields = s.Substring(at, close - at).Split(',').Select(f => f.Trim().Split('=')).ToDictionary(f => f[0], f => f[1]);
            at = close + 1;
            bool? Tri(string key) => fields[key] switch { "T" => true, "F" => false, "-" => null, _ => throw new FormatException("tri") };
            int? Ms(string key) => fields[key] == "-" ? null : int.Parse(fields[key], CultureInfo.InvariantCulture);
            RmkMorseMode? mode = fields["mode"] == "-" ? null : Enum.Parse<RmkMorseMode>(fields["mode"]);
            return RmkProfile.Make(mode, Ms("hold"), Ms("gap"), Tri("uni"), Tri("flow")).Bits;
        }

        private byte Hid()
        {
            var name = Word();
            var found = RmkTables.Hid.Where(h => h.Name == name).Select(h => (byte?)h.Value).FirstOrDefault();
            return found ?? throw new FormatException("hid");
        }

        private byte Num8() => checked((byte)Number(Word()));

        public RmkKeyAction KeyAction()
        {
            var name = Word();
            switch (name)
            {
                case "No": return RmkKeyAction.None;
                case "Transparent": return RmkKeyAction.Transparent;
                case "Morse": { Expect('('); var n = Num8(); Expect(')'); return RmkKeyAction.Morse(n); }
                case "Single": { Expect('('); var a = Action(); Expect(')'); return RmkKeyAction.Single(a); }
                case "Tap": { Expect('('); var a = Action(); Expect(')'); return RmkKeyAction.Tap(a); }
                case "TapHold":
                {
                    Expect('('); var tap = Action(); Expect(','); var hold = Action(); Expect(',');
                    var profile = Profile();
                    Expect(')');
                    return RmkKeyAction.TapHold(tap, hold, profile);
                }
                default: throw new FormatException("key action");
            }
        }

        private RmkAction Action()
        {
            var name = Word();
            if (name == "No") return RmkAction.None;
            if (name == "TriLayerLower") return new RmkAction(RmkActionKind.TriLayerLower);
            if (name == "TriLayerUpper") return new RmkAction(RmkActionKind.TriLayerUpper);
            if (!Enum.TryParse<RmkActionKind>(name, out var kind)) throw new FormatException("action");
            Expect('(');
            RmkAction result;
            switch (kind)
            {
                case RmkActionKind.Key: result = RmkAction.Press(Key()); break;
                case RmkActionKind.Modifier: result = RmkAction.Modifier(Mods()); break;
                case RmkActionKind.OneShotModifier: result = RmkAction.OneShotMods(Mods()); break;
                case RmkActionKind.KeyWithModifier: { var h = Hid(); Expect(','); result = RmkAction.KeyWithMods(h, Mods()); break; }
                case RmkActionKind.LayerOnWithModifier: { var n = Num8(); Expect(','); result = RmkAction.LayerWithMods(n, Mods()); break; }
                case RmkActionKind.OneShotKey: result = RmkAction.OneShotHid(Hid()); break;
                case RmkActionKind.Light:
                {
                    var n = Word();
                    var i = Array.IndexOf(RmkTables.Light, n);
                    result = i >= 0 ? RmkAction.Light(i) : throw new FormatException("light");
                    break;
                }
                case RmkActionKind.KeyboardControl:
                {
                    var n = Word();
                    var i = Array.IndexOf(RmkTables.KeyboardControl, n);
                    result = i >= 0 ? RmkAction.Control(i) : throw new FormatException("control");
                    break;
                }
                case RmkActionKind.Special:
                {
                    var n = Word();
                    result = n == "GraveEscape" ? RmkAction.Special(RmkAction.SpecialGraveEscape) : n == "Repeat" ? RmkAction.Special(RmkAction.SpecialRepeat) : throw new FormatException("special");
                    break;
                }
                default: result = new RmkAction(kind) { Number = Num8() }; break;
            }
            Expect(')');
            return result;
        }

        private RmkKey Key()
        {
            var kind = Word();
            Expect('(');
            var name = Word();
            Expect(')');
            switch (kind)
            {
                case "Hid": { var v = RmkTables.Hid.Where(h => h.Name == name).Select(h => (byte?)h.Value).FirstOrDefault(); return RmkKey.Hid(v ?? throw new FormatException("hid")); }
                case "Consumer": { var v = RmkTables.Consumer.Where(h => h.Name == name).Select(h => (ushort?)h.Value).FirstOrDefault(); return new RmkKey(RmkKeyKind.Consumer, v ?? throw new FormatException("consumer")); }
                case "SystemControl": { var v = RmkTables.System.Where(h => h.Name == name).Select(h => (byte?)h.Value).FirstOrDefault(); return new RmkKey(RmkKeyKind.SystemControl, v ?? throw new FormatException("system")); }
                default: throw new FormatException("key");
            }
        }
    }
}
