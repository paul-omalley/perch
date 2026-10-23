using Perch.Keyboards.Core;
using Xunit;

namespace Perch.Keyboards.Tests;

public class TypingWordTests
{
    [Fact]
    public void TheWordListIsAboutAThousandCleanUniqueWords()
    {
        var words = TypingWords.All;
        Assert.InRange(words.Length, 1000, 1300);
        Assert.Equal(words.Length, words.Distinct().Count());
        Assert.All(words, w => Assert.Matches("^[a-z]{2,12}$", w));
    }

    private static TypingOptions Plain(TypingLimit l = TypingLimit.Words25) => new(l, false, false, false, false);

    [Fact]
    public void TheSameSeedGivesTheSameWords()
    {
        var a = TypingWordGenerator.Generate(Plain(), 40, new Random(7));
        var b = TypingWordGenerator.Generate(Plain(), 40, new Random(7));
        var c = TypingWordGenerator.Generate(Plain(), 40, new Random(8));
        Assert.Equal(a, b);
        Assert.NotEqual(a, c);
        Assert.Equal(40, a.Count);
        Assert.All(a, w => Assert.Contains(w, TypingWords.All));
    }

    [Fact]
    public void NumbersPunctuationAndSymbolsChangeTheText()
    {
        var numbers = TypingWordGenerator.Generate(Plain() with { Numbers = true }, 300, new Random(1));
        Assert.Contains(numbers, w => w.All(char.IsDigit));
        var punct = TypingWordGenerator.Generate(Plain() with { Punctuation = true }, 300, new Random(1));
        Assert.Contains(punct, w => w.EndsWith('.') || w.EndsWith('?'));
        Assert.Contains(punct, w => w.EndsWith(','));
        Assert.Contains(punct, w => char.IsUpper(w[0]));
        Assert.Matches("[.?]$", punct[^1]);
        var symbols = TypingWordGenerator.Generate(Plain() with { Symbols = true }, 300, new Random(1));
        Assert.Contains(symbols, w => TypingWordGenerator.SymbolTokens.Contains(w));
        Assert.Contains(symbols, w => TypingWords.All.Contains(w));
    }

    [Fact]
    public void TheAdaptiveModeLeansTowardsWeakKeys()
    {
        var weak = new Dictionary<char, double> { ['q'] = 1.0, ['z'] = 1.0 };
        Assert.True(TypingWordGenerator.Weight("quiz", weak) > TypingWordGenerator.Weight("the", weak));
        Assert.Equal(1, TypingWordGenerator.Weight("quiz", null));
        var opts = Plain(TypingLimit.Words100) with { Adaptive = true };
        int Hits(IEnumerable<string> ws) => ws.Count(w => w.Contains('q') || w.Contains('z'));
        var adaptive = Hits(TypingWordGenerator.Generate(opts, 2000, new Random(3), weak));
        var plain = Hits(TypingWordGenerator.Generate(opts with { Adaptive = false }, 2000, new Random(3), weak));
        Assert.True(adaptive > plain * 2, $"{adaptive} against {plain}");
    }
}

public class TypingSessionTests
{
    private static TypingOptions Words => new(TypingLimit.Words10, false, false, false, false);
    private static TypingOptions Timed(TypingLimit l = TypingLimit.Seconds15) => new(l, false, false, false, false);

    private static long Type(TypingSession s, string text, long start, long step) { var t = start; foreach (var c in text) { s.Type(c, t); t += step; } return t - step; }

    [Fact]
    public void WpmIsCorrectCharactersOverFiveAMinute()
    {
        var s = new TypingSession("hello world", Words);
        // 11 characters, 100 ms apart: the clock runs from the first key to the last, 1.0 s.
        Type(s, "hello world", 1000, 100);
        Assert.True(s.IsFinished);
        var r = s.Result();
        Assert.Equal(1.0, r.Seconds, 2);
        Assert.Equal(Math.Round(11 / 5.0 / (1.0 / 60), 1), r.Wpm);
        Assert.Equal(r.Wpm, r.RawWpm);
        Assert.Equal(100, r.Accuracy);
        Assert.Equal(11, r.CorrectChars);
    }

    [Fact]
    public void WrongKeysCostAccuracyAndWpmAndAreCountedPerKey()
    {
        var s = new TypingSession("cat cat", Words);
        Type(s, "cxt cxt", 0, 200);
        var r = s.Result();
        Assert.Equal(5, r.CorrectChars);
        Assert.Equal(7, r.TypedChars);
        Assert.True(r.Wpm < r.RawWpm);
        Assert.Equal(Math.Round(100.0 * 5 / 7, 1), r.Accuracy);
        Assert.Equal(2, r.ErrorsByKey['a']);
        Assert.Equal(2, r.KeystrokesByKey['a']);
        Assert.False(r.ErrorsByKey.ContainsKey('c'));
        Assert.Equal(StateOfAll(s), new[] { TypingCharState.Correct, TypingCharState.Wrong, TypingCharState.Correct, TypingCharState.Correct, TypingCharState.Correct, TypingCharState.Wrong, TypingCharState.Correct });
    }

    private static TypingCharState[] StateOfAll(TypingSession s) => Enumerable.Range(0, s.Target.Length).Select(s.StateAt).ToArray();

    [Fact]
    public void BackspaceTakesTheLastCharacterBackAndCannotGoPastTheStart()
    {
        var s = new TypingSession("abc", Words);
        s.Backspace(0);
        Assert.Equal(0, s.Caret);
        s.Type('a', 0); s.Type('x', 100);
        Assert.Equal(TypingCharState.Wrong, s.StateAt(1));
        s.Backspace(200);
        Assert.Equal(1, s.Caret);
        Assert.Equal(TypingCharState.Untyped, s.StateAt(1));
        s.Type('b', 300); s.Type('c', 400);
        Assert.True(s.IsFinished);
        var r = s.Result();
        Assert.Equal(3, r.CorrectChars);
        Assert.Equal(4, r.Keystrokes);             // the wrong key still counted as a keystroke
        Assert.Equal(75, r.Accuracy);
    }

    [Fact]
    public void ATimedTestEndsWhenItsTimeIsUpAndIgnoresLaterKeys()
    {
        var s = new TypingSession(new string('a', 500), Timed(TypingLimit.Seconds15));
        Assert.Equal(15, s.SecondsLeft(0));
        s.Type('a', 1000);
        Assert.Equal(15, s.SecondsLeft(1000));
        Assert.Equal(10, s.SecondsLeft(6000), 3);
        s.Tick(16000);
        Assert.True(s.IsFinished);
        var caret = s.Caret;
        s.Type('a', 17000);
        Assert.Equal(caret, s.Caret);
        Assert.Equal(15, s.Result().Seconds, 2);
    }

    [Fact]
    public void ASteadyPaceIsFullyConsistentAndAnUnevenOneIsNot()
    {
        var steady = new TypingSession(new string('a', 400), Timed(TypingLimit.Seconds15));
        for (var i = 0; i < 15 * 5; i++) steady.Type('a', i * 200L);
        steady.Tick(15000);
        Assert.Equal(100, steady.Result().Consistency);
        var uneven = new TypingSession(new string('a', 800), Timed(TypingLimit.Seconds15));
        for (var sec = 0; sec < 15; sec++) for (var i = 0; i < (sec % 2 == 0 ? 10 : 1); i++) uneven.Type('a', sec * 1000L + i * 90);
        uneven.Tick(15000);
        Assert.InRange(uneven.Result().Consistency, 0, 60);
    }

    [Fact]
    public void TheStoreKeepsOnlyScoresAndCountsNeverText()
    {
        var store = new TypingStore();
        var opts = Words;
        var s = new TypingSession("secretpassword", opts);
        Type(s, "secretpassword", 0, 100);
        store.Add(s.Result(), opts, new DateTime(2026, 10, 24));
        var json = store.ToJson();
        Assert.DoesNotContain("secretpassword", json);
        Assert.DoesNotContain("secret", json);
        Assert.Single(store.History);
        Assert.Equal(TypingStore.FromJson(json).History[0].Wpm, store.History[0].Wpm);
        Assert.Equal(3, store.Strokes["s"]);                       // s in secretpassword: secret(1) password(2)
        for (var i = 0; i < 80; i++) store.Add(s.Result(), opts, new DateTime(2026, 10, 25));
        Assert.Equal(TypingStore.MaxHistory, store.History.Count);
        Assert.Equal(new DateTime(2026, 10, 25), store.History[0].When);
        Assert.Empty(TypingStore.FromJson("not json").History);
    }

    [Fact]
    public void WeakKeysNeedEnoughStrokesAndSomeErrors()
    {
        var store = new TypingStore();
        store.Strokes["q"] = 10; store.Errors["q"] = 5;
        store.Strokes["w"] = 2; store.Errors["w"] = 2;       // too few strokes to judge
        store.Strokes["e"] = 50; store.Errors["e"] = 0;
        var weak = store.WeakKeys();
        Assert.Equal(0.5, weak['q']);
        Assert.Single(weak);
        store.ClearKeyCounts();
        Assert.Empty(store.WeakKeys());
    }
}

public class KeyTesterModelTests
{
    private static KeyTestEvent Down(string name, int vk, long t, int scan = 0x1E, bool ext = false) => new(vk, scan, ext, true, t, name);
    private static KeyTestEvent Up(string name, int vk, long t, int scan = 0x1E, bool ext = false) => new(vk, scan, ext, false, t, name);

    [Fact]
    public void RolloverIsTheMostKeysHeldAtOnce()
    {
        var m = new KeyTesterModel();
        m.Process(Down("A", 0x41, 0)); m.Process(Down("S", 0x53, 10, 0x1F)); m.Process(Down("D", 0x44, 20, 0x20));
        Assert.Equal(3, m.HeldCount);
        Assert.Equal(new[] { "A", "S", "D" }, m.HeldNames);
        m.Process(Up("S", 0x53, 100, 0x1F));
        m.Process(Down("F", 0x46, 120, 0x21));
        Assert.Equal(3, m.MaxHeld);
        Assert.Equal(4, m.Presses);
        Assert.Contains("held 90 ms", m.Lines.First(l => l.Text.StartsWith("S up")).Text);
    }

    [Fact]
    public void LinesShowNameCodesModifiersAndTimes()
    {
        var m = new KeyTesterModel();
        m.Process(Down("Ctrl", 0xA2, 1000, 0x1D));
        m.Process(Down("C", 0x43, 1500, 0x2E));
        var line = m.Lines[0].Text;
        Assert.Contains("C down at 0.500 s", line);
        Assert.Contains("vk 0x43, scan 0x2E", line);
        Assert.Contains("modifiers Ctrl", line);
        Assert.Contains("2 held", line);
    }

    [Fact]
    public void ChatterIsASecondDownSoonAfterAnUp()
    {
        var m = new KeyTesterModel();
        m.Process(Down("A", 0x41, 0)); m.Process(Up("A", 0x41, 80));
        m.Process(Down("A", 0x41, 92));
        Assert.Equal(1, m.ChatterCount);
        Assert.Contains("12 ms after it came up", m.Lines.First(l => l.Kind == KeyTestKind.Chatter).Text);
        m.Process(Up("A", 0x41, 150)); m.Process(Down("A", 0x41, 1000));
        Assert.Equal(1, m.ChatterCount);                       // a normal gap is not chatter
    }

    [Fact]
    public void RepeatDelayAndRateAreMeasuredFromTheRepeats()
    {
        var m = new KeyTesterModel();
        m.Process(Down("A", 0x41, 0));
        m.Process(Down("A", 0x41, 500));                     // first repeat: the delay
        m.Process(Down("A", 0x41, 533)); m.Process(Down("A", 0x41, 566)); m.Process(Down("A", 0x41, 599));
        Assert.Equal(500, m.RepeatDelayMs);
        Assert.Equal(1000.0 / 33, m.RepeatRate!.Value, 1);
        Assert.Equal(1, m.HeldCount);
        Assert.Equal(1, m.Presses);                           // repeats are not new presses
        Assert.Single(m.Lines.Where(l => l.Kind == KeyTestKind.Repeat));
    }

    [Fact]
    public void SameVirtualKeyOnTheOtherSideIsAnotherKeyAndResetClears()
    {
        var m = new KeyTesterModel();
        m.Process(Down("Left Shift", 0xA0, 0, 0x2A)); m.Process(Down("Right Shift", 0xA1, 5, 0x36));
        Assert.Equal(2, m.HeldCount);
        m.Reset();
        Assert.Equal(0, m.HeldCount); Assert.Empty(m.Lines); Assert.Equal(0, m.MaxHeld);
    }
}

public class MatrixTesterTests
{
    [Fact]
    public void RowsPerPacketAndBytesFollowTheColumnCount()
    {
        Assert.Equal(1, ViaMatrix.BytesPerRow(6)); Assert.Equal(2, ViaMatrix.BytesPerRow(16)); Assert.Equal(4, ViaMatrix.BytesPerRow(25));
        Assert.Equal(28, ViaMatrix.RowsPerPacket(6)); Assert.Equal(14, ViaMatrix.RowsPerPacket(16)); Assert.Equal(7, ViaMatrix.RowsPerPacket(25));
        Assert.Equal(MatrixReplyLayout.From3, ViaMatrix.LayoutFor(12));
        Assert.Equal(MatrixReplyLayout.From2, ViaMatrix.LayoutFor(9));
        Assert.Equal(new byte[] { 0x02, 0x03, 0x0E }, ViaMatrix.Request(14).Take(3));
    }

    private static byte[] Reply(int start, params byte[] rowBytes) { var r = new byte[32]; r[0] = 2; r[1] = 3; rowBytes.CopyTo(r, start); return r; }

    [Fact]
    public void RowsAreBigEndianBytesWithColumnZeroLowest()
    {
        var one = ViaMatrix.ParseRows(Reply(2, 0b101, 0, 0x40), 0, 3, 6, MatrixReplyLayout.From2)!;
        Assert.Equal(new uint[] { 0b101, 0, 0x40 }, one);
        var two = ViaMatrix.ParseRows(Reply(3, 0x01, 0x02, 0x80, 0x00), 0, 2, 16, MatrixReplyLayout.From3)!;
        Assert.Equal(new uint[] { 0x0102, 0x8000 }, two);
        Assert.Null(ViaMatrix.ParseRows(new byte[32], 0, 2, 6, MatrixReplyLayout.From2));
        Assert.Null(ViaMatrix.ParseRows(null, 0, 2, 6, MatrixReplyLayout.From2));
    }

    [Fact]
    public void TheTesterRemembersEverySwitchSeenAndCountsThoseDown()
    {
        var t = new MatrixTesterState();
        Assert.False(t.HasRead);
        t.Update(new uint[] { 0, 0 }, 6);
        Assert.True(t.HasRead);
        Assert.Equal(0, t.Seen.Count);
        t.Update(new uint[] { 0b11, 0b100000 }, 6);
        Assert.Equal(3, t.DownCount);
        t.Update(new uint[] { 0b10, 0 }, 6);
        Assert.Equal(1, t.DownCount);
        Assert.Equal(3, t.Seen.Count);
        Assert.Equal(3, t.MaxDown);
        Assert.Contains((1, 5), t.Seen);
        t.Reset();
        Assert.Empty(t.Seen); Assert.Equal(0, t.DownCount);
    }

    private sealed class MatrixKeyboard : IViaTransport
    {
        public uint[] Rows = new uint[8];
        public int Cols = 6;
        public bool NewLayout;
        public List<byte[]> Sent { get; } = new();
        public byte[]? Transact(byte[] p, int timeout)
        {
            Sent.Add((byte[])p.Clone());
            var r = new byte[32]; Array.Copy(p, r, 32);
            if (p[0] != 2 || p[1] != 3) { r[0] = 0xFF; return r; }
            var w = ViaMatrix.BytesPerRow(Cols);
            var start = NewLayout ? 3 : 2;
            var offset = NewLayout ? p[2] : 0;
            for (var i = 0; i < ViaMatrix.RowsPerPacket(Cols) && offset + i < Rows.Length; i++)
                for (var b = 0; b < w; b++) r[start + i * w + b] = (byte)(Rows[offset + i] >> (8 * (w - 1 - b)));
            return r;
        }
    }

    [Theory]
    [InlineData(false)]
    [InlineData(true)]
    public void TheSessionReadsAWholeMatrixWithOnlyReads(bool newLayout)
    {
        var kb = new MatrixKeyboard { NewLayout = newLayout, Cols = 16, Rows = Enumerable.Range(0, 20).Select(i => (uint)(1 << (i % 16))).ToArray() };
        var session = new ViaSession(kb);
        var rows = session.ReadMatrix(20, 16, newLayout ? MatrixReplyLayout.From3 : MatrixReplyLayout.From2)!;
        Assert.Equal(20, rows.Length);
        Assert.Equal(1u << 3, rows[3]);
        if (newLayout) Assert.Equal(1u << 15, rows[15]); else Assert.Equal(0u, rows[15]);      // the older layout cannot reach past the first packet
        Assert.All(kb.Sent, p => Assert.Equal(new byte[] { 2, 3 }, p.Take(2)));
        Assert.Equal(newLayout ? 2 : 1, kb.Sent.Count);
    }

    [Fact]
    public void ASilentKeyboardGivesNothing()
    {
        var session = new ViaSession(new FakeViaKeyboard { DropEverything = true }) { DefaultTimeoutMs = 10 };
        Assert.Null(session.ReadMatrix(8, 6, MatrixReplyLayout.From2));
    }
}
