using System.Security.Cryptography;

namespace Perch.Keyboards.Core;

/// <summary>The data is not a well-formed .xz file that this reader understands. The message is a plain sentence.</summary>
public sealed class XzException : Exception
{
    public XzException(string message) : base(message) { }
}

/// <summary>
/// A small reader for the .xz container with LZMA2 inside (the form a Vial keyboard stores its definition in), written from the published
/// .xz file format and LZMA specifications. It decodes whole files held in memory, checks the block check (none, CRC32, CRC64 or SHA-256),
/// the index and the footer, and refuses anything it does not understand (other filters, huge output) rather than guessing.
/// The .NET class library has no xz or LZMA reader, and a package for one would be far larger than this.
/// </summary>
public static class Xz
{
    /// <summary>Output larger than this is refused: a keyboard's definition is a few kilobytes.</summary>
    public const int DefaultMaxOutput = 8 * 1024 * 1024;

    private static readonly byte[] Magic = { 0xFD, 0x37, 0x7A, 0x58, 0x5A, 0x00 };

    public static bool LooksLikeXz(byte[] data) => data.Length >= 6 && data.AsSpan(0, 6).SequenceEqual(Magic);

    public static byte[]? TryDecode(byte[] data, int maxOutput = DefaultMaxOutput)
    {
        try { return Decode(data, maxOutput); } catch (XzException) { return null; }
    }

    /// <summary>The decoded bytes of a single-stream .xz file. Throws <see cref="XzException"/> if it is damaged or uses something unsupported.</summary>
    public static byte[] Decode(byte[] data, int maxOutput = DefaultMaxOutput)
    {
        if (!LooksLikeXz(data)) throw new XzException("That is not an .xz file.");
        if (data.Length < 12 + 12) throw new XzException("The .xz data is too short.");
        // Stream header: magic, two flag bytes, CRC32 of the flags.
        if (data[6] != 0 || (data[7] & 0xF0) != 0) throw new XzException("The .xz stream flags are not understood.");
        var checkType = data[7] & 0x0F;
        if (Crc32.Compute(data.AsSpan(6, 2)) != ReadU32(data, 8)) throw new XzException("The .xz stream header is damaged.");
        var checkSize = CheckSize(checkType);

        var output = new Output(maxOutput);
        var pos = 12;
        var records = new List<(long Unpadded, long Uncompressed)>();
        while (true)
        {
            if (pos >= data.Length) throw new XzException("The .xz data ends before its index.");
            if (data[pos] == 0) break;                                   // the index
            var outputStart = output.Length;
            pos = DecodeBlock(data, pos, checkType, checkSize, output, out var unpadded);
            records.Add((unpadded, output.Length - outputStart));
        }
        // Index: 0x00, record count, (unpadded size, uncompressed size) per record, padding, CRC32.
        var indexStart = pos;
        pos++;
        var count = ReadVarint(data, ref pos);
        if (count != records.Count) throw new XzException("The .xz index does not match its blocks.");
        for (var i = 0; i < records.Count; i++)
        {
            var unpadded = ReadVarint(data, ref pos);
            var uncompressed = ReadVarint(data, ref pos);
            if (unpadded != records[i].Unpadded || uncompressed != records[i].Uncompressed) throw new XzException("The .xz index does not match its blocks.");
        }
        while ((pos - indexStart) % 4 != 0)
        {
            if (pos >= data.Length || data[pos] != 0) throw new XzException("The .xz index is damaged.");
            pos++;
        }
        if (pos + 4 > data.Length || Crc32.Compute(data.AsSpan(indexStart, pos - indexStart)) != ReadU32(data, pos)) throw new XzException("The .xz index is damaged.");
        pos += 4;
        // Stream footer: CRC32, backward size, flags, "YZ".
        if (pos + 12 > data.Length) throw new XzException("The .xz footer is missing.");
        if (data[pos + 10] != 0x59 || data[pos + 11] != 0x5A) throw new XzException("The .xz footer is damaged.");
        if (data[pos + 8] != data[6] || data[pos + 9] != data[7]) throw new XzException("The .xz footer does not match its header.");
        if (Crc32.Compute(data.AsSpan(pos + 4, 6)) != ReadU32(data, pos)) throw new XzException("The .xz footer is damaged.");
        return output.ToArray();
    }

    private static int CheckSize(int type) => type switch
    {
        0 => 0, 1 => 4, 4 => 8, 10 => 32,
        _ => throw new XzException("This .xz file uses a check type that is not supported."),
    };

    /// <summary>Decode one block; returns where the next thing starts. <paramref name="unpadded"/> is header plus compressed data plus check, as the index counts it.</summary>
    private static int DecodeBlock(byte[] data, int start, int checkType, int checkSize, Output output, out long unpadded)
    {
        var headerSize = (data[start] + 1) * 4;
        if (start + headerSize > data.Length) throw new XzException("The .xz block header is cut short.");
        if (Crc32.Compute(data.AsSpan(start, headerSize - 4)) != ReadU32(data, start + headerSize - 4)) throw new XzException("The .xz block header is damaged.");
        var p = start + 2;
        var flags = data[start + 1];
        var filterCount = (flags & 3) + 1;
        long? declaredCompressed = null, declaredUncompressed = null;
        var headerEnd = start + headerSize - 4;
        if ((flags & 0x40) != 0) declaredCompressed = ReadVarint(data, ref p, headerEnd);
        if ((flags & 0x80) != 0) declaredUncompressed = ReadVarint(data, ref p, headerEnd);
        if ((flags & 0x3C) != 0) throw new XzException("The .xz block header uses flags that are not understood.");
        if (filterCount != 1) throw new XzException("This .xz file uses more than one filter, which is not supported.");
        var filterId = ReadVarint(data, ref p, headerEnd);
        var propsSize = ReadVarint(data, ref p, headerEnd);
        if (filterId != 0x21 || propsSize != 1 || p >= headerEnd) throw new XzException("This .xz file does not use LZMA2, which is the only filter supported.");
        if (data[p] > 40) throw new XzException("The .xz dictionary size is not valid.");
        p += (int)propsSize;
        for (; p < headerEnd; p++) if (data[p] != 0) throw new XzException("The .xz block header is damaged.");

        var dataStart = start + headerSize;
        var outStart = output.Length;
        var used = Lzma2.Decode(data, dataStart, output);
        if (declaredCompressed != null && declaredCompressed != used) throw new XzException("The .xz block is not the size its header says.");
        if (declaredUncompressed != null && declaredUncompressed != output.Length - outStart) throw new XzException("The .xz block is not the size its header says.");
        var pos = dataStart + used;
        // The compressed data is padded to a multiple of four bytes, then comes the check.
        var padEnd = dataStart + ((used + 3) & ~3);
        for (; pos < padEnd; pos++) if (pos >= data.Length || data[pos] != 0) throw new XzException("The .xz block padding is damaged.");
        if (pos + checkSize > data.Length) throw new XzException("The .xz block check is missing.");
        var block = output.Span(outStart);
        switch (checkType)
        {
            case 1: if (Crc32.Compute(block) != ReadU32(data, pos)) throw new XzException("The .xz data failed its CRC32 check."); break;
            case 4: if (Crc64.Compute(block) != ReadU64(data, pos)) throw new XzException("The .xz data failed its CRC64 check."); break;
            case 10: if (!SHA256.HashData(block).AsSpan().SequenceEqual(data.AsSpan(pos, 32))) throw new XzException("The .xz data failed its SHA-256 check."); break;
        }
        unpadded = headerSize + used + checkSize;
        return pos + checkSize;
    }

    private static long ReadVarint(byte[] data, ref int pos, int limit = -1)
    {
        var end = limit >= 0 ? limit : data.Length;
        long value = 0;
        for (var i = 0; i < 9; i++)
        {
            if (pos >= end) throw new XzException("The .xz data ends in the middle of a number.");
            var b = data[pos++];
            value |= (long)(b & 0x7F) << (7 * i);
            if ((b & 0x80) == 0) return value;
        }
        throw new XzException("The .xz data has a number that is too long.");
    }

    private static uint ReadU32(byte[] data, int pos) =>
        pos + 4 > data.Length ? throw new XzException("The .xz data is cut short.") : (uint)(data[pos] | data[pos + 1] << 8 | data[pos + 2] << 16 | data[pos + 3] << 24);

    private static ulong ReadU64(byte[] data, int pos) => ReadU32(data, pos) | (ulong)ReadU32(data, pos + 4) << 32;

    // ---- output buffer, which is also the LZMA dictionary

    internal sealed class Output
    {
        private byte[] buffer = new byte[4096];
        private readonly int max;
        public int Length { get; private set; }
        public Output(int max) { this.max = max; }

        public byte this[int index] => buffer[index];

        public void Append(byte b)
        {
            if (Length >= max) throw new XzException("The .xz data would expand to more than Perch will accept.");
            if (Length == buffer.Length) Array.Resize(ref buffer, Math.Min(Math.Max(buffer.Length * 2, 4096), max));
            buffer[Length++] = b;
        }

        public void Append(byte[] source, int offset, int count)
        {
            if (count > max - Length) throw new XzException("The .xz data would expand to more than Perch will accept.");
            if (Length + count > buffer.Length) Array.Resize(ref buffer, Math.Min(Math.Max(buffer.Length * 2, Length + count), max));
            Array.Copy(source, offset, buffer, Length, count);
            Length += count;
        }

        public ReadOnlySpan<byte> Span(int from) => buffer.AsSpan(from, Length - from);
        public byte[] ToArray() => buffer.AsSpan(0, Length).ToArray();
    }

    // ---- LZMA2

    private static class Lzma2
    {
        /// <summary>Decode chunks from <paramref name="start"/> until the end marker. Returns how many input bytes were used (the end marker included).</summary>
        public static int Decode(byte[] data, int start, Output output)
        {
            var pos = start;
            var lzma = new LzmaDecoder();
            var needDictReset = true;
            var needProps = true;
            var dictStart = output.Length;
            while (true)
            {
                if (pos >= data.Length) throw new XzException("The .xz data ends before the end of the compressed block.");
                var control = data[pos++];
                if (control == 0) return pos - start;
                if (control < 0x80)
                {
                    // Uncompressed chunk: 1 resets the dictionary, 2 does not. Nothing else below 0x80 is valid.
                    if (control > 2) throw new XzException("The .xz data has a chunk of a kind that does not exist.");
                    if (pos + 2 > data.Length) throw new XzException("The .xz data is cut short.");
                    var size = (data[pos] << 8 | data[pos + 1]) + 1;
                    pos += 2;
                    if (control == 1) { dictStart = output.Length; needDictReset = false; }
                    else if (needDictReset) throw new XzException("The .xz data does not start with a dictionary reset.");
                    if (pos + size > data.Length) throw new XzException("The .xz data is cut short.");
                    output.Append(data, pos, size);
                    pos += size;
                    continue;
                }
                if (pos + 4 > data.Length) throw new XzException("The .xz data is cut short.");
                var unpacked = ((control & 0x1F) << 16 | data[pos] << 8 | data[pos + 1]) + 1;
                var packed = (data[pos + 2] << 8 | data[pos + 3]) + 1;
                pos += 4;
                var reset = (control >> 5) & 3;
                if (reset == 3) { dictStart = output.Length; needDictReset = false; }
                else if (needDictReset) throw new XzException("The .xz data does not start with a dictionary reset.");
                if (reset >= 2)
                {
                    if (pos >= data.Length) throw new XzException("The .xz data is cut short.");
                    lzma.SetProperties(data[pos++]);
                    needProps = false;
                }
                else if (needProps) throw new XzException("The .xz data does not say how to decode its first chunk.");
                if (reset >= 1) lzma.ResetState();
                if (pos + packed > data.Length) throw new XzException("The .xz data is cut short.");
                lzma.DecodeChunk(data, pos, packed, unpacked, output, dictStart);
                pos += packed;
            }
        }
    }

    // ---- LZMA

    private sealed class LzmaDecoder
    {
        private const int NumStates = 12, PosStatesMax = 16, EndPosModelIndex = 14, NumFullDistances = 128, NumAlignBits = 4;

        private int lc, lp, pb;
        private ushort[] literal = Array.Empty<ushort>();
        private readonly ushort[] isMatch = new ushort[NumStates << 4];
        private readonly ushort[] isRep = new ushort[NumStates];
        private readonly ushort[] isRepG0 = new ushort[NumStates];
        private readonly ushort[] isRepG1 = new ushort[NumStates];
        private readonly ushort[] isRepG2 = new ushort[NumStates];
        private readonly ushort[] isRep0Long = new ushort[NumStates << 4];
        private readonly ushort[] posSlot = new ushort[4 << 6];
        private readonly ushort[] specPos = new ushort[1 + NumFullDistances - EndPosModelIndex];
        private readonly ushort[] align = new ushort[1 << NumAlignBits];
        private readonly LenDecoder len = new();
        private readonly LenDecoder repLen = new();
        private int state;
        private uint rep0, rep1, rep2, rep3;

        public void SetProperties(byte props)
        {
            if (props >= 9 * 5 * 5) throw new XzException("The .xz data has invalid compression properties.");
            lc = props % 9;
            var rest = props / 9;
            lp = rest % 5;
            pb = rest / 5;
            if (lc + lp > 4) throw new XzException("The .xz data has invalid compression properties.");
            literal = new ushort[0x300 << (lc + lp)];
        }

        public void ResetState()
        {
            Fill(literal); Fill(isMatch); Fill(isRep); Fill(isRepG0); Fill(isRepG1); Fill(isRepG2); Fill(isRep0Long);
            Fill(posSlot); Fill(specPos); Fill(align); len.Reset(); repLen.Reset();
            state = 0; rep0 = rep1 = rep2 = rep3 = 0;
        }

        private static void Fill(ushort[] a) => Array.Fill(a, (ushort)1024);

        public void DecodeChunk(byte[] data, int start, int packed, int unpacked, Output output, int dictStart)
        {
            var rc = new RangeDecoder(data, start, packed);
            var target = output.Length + unpacked;
            var posMask = (1 << pb) - 1;
            var litPosMask = (1 << lp) - 1;
            while (output.Length < target)
            {
                var pos = output.Length - dictStart;
                var posState = pos & posMask;
                if (rc.Bit(isMatch, (state << 4) + posState) == 0)
                {
                    var prev = pos > 0 ? output[output.Length - 1] : 0;
                    var litBase = 0x300 * (((pos & litPosMask) << lc) + (prev >> (8 - lc)));
                    var symbol = 1;
                    if (state >= 7)
                    {
                        if ((uint)pos <= rep0) throw new XzException("The .xz data refers back past its start.");
                        int matchByte = output[output.Length - (int)rep0 - 1];
                        while (symbol < 0x100)
                        {
                            var matchBit = (matchByte >> 7) & 1;
                            matchByte <<= 1;
                            var bit = rc.Bit(literal, litBase + ((1 + matchBit) << 8) + symbol);
                            symbol = symbol << 1 | bit;
                            if (matchBit != bit) break;
                        }
                    }
                    while (symbol < 0x100) symbol = symbol << 1 | rc.Bit(literal, litBase + symbol);
                    output.Append((byte)symbol);
                    state = state < 4 ? 0 : state < 10 ? state - 3 : state - 6;
                    continue;
                }
                int length;
                if (rc.Bit(isRep, state) == 0)
                {
                    rep3 = rep2; rep2 = rep1; rep1 = rep0;
                    length = len.Decode(rc, posState);
                    state = state < 7 ? 7 : 10;
                    rep0 = DecodeDistance(rc, length);
                    if (rep0 == 0xFFFFFFFF) throw new XzException("The .xz data has an unexpected end marker.");
                }
                else
                {
                    if (pos == 0) throw new XzException("The .xz data refers back past its start.");
                    if (rc.Bit(isRepG0, state) == 0)
                    {
                        if (rc.Bit(isRep0Long, (state << 4) + posState) == 0)
                        {
                            // A "short rep": one byte from the last distance.
                            if ((uint)pos <= rep0) throw new XzException("The .xz data refers back past its start.");
                            state = state < 7 ? 9 : 11;
                            output.Append(output[output.Length - (int)rep0 - 1]);
                            continue;
                        }
                    }
                    else
                    {
                        uint distance;
                        if (rc.Bit(isRepG1, state) == 0) distance = rep1;
                        else
                        {
                            if (rc.Bit(isRepG2, state) == 0) distance = rep2;
                            else { distance = rep3; rep3 = rep2; }
                            rep2 = rep1;
                        }
                        rep1 = rep0;
                        rep0 = distance;
                    }
                    length = repLen.Decode(rc, posState);
                    state = state < 7 ? 8 : 11;
                }
                length += 2;
                if ((uint)pos <= rep0) throw new XzException("The .xz data refers back past its start.");
                if (length > target - output.Length) throw new XzException("The .xz data has a match that runs past its chunk.");
                var from = output.Length - (int)rep0 - 1;
                for (var i = 0; i < length; i++) output.Append(output[from + i]);
            }
            if (!rc.Finished) throw new XzException("The .xz chunk did not use all of its compressed bytes.");
        }

        private uint DecodeDistance(RangeDecoder rc, int length)
        {
            var lenState = length < 4 ? length : 3;
            var slot = rc.BitTree(posSlot, lenState << 6, 6);
            if (slot < 4) return (uint)slot;
            var directBits = (slot >> 1) - 1;
            var distance = (uint)(2 | (slot & 1)) << directBits;
            if (slot < EndPosModelIndex)
                return distance + (uint)rc.ReverseBitTree(specPos, (int)distance - slot - 1, directBits);
            distance += rc.Direct(directBits - NumAlignBits) << NumAlignBits;
            return distance + (uint)rc.ReverseBitTree(align, 0, NumAlignBits);
        }

        private sealed class LenDecoder
        {
            private readonly ushort[] choice = new ushort[2];
            private readonly ushort[] low = new ushort[PosStatesMax << 3];
            private readonly ushort[] mid = new ushort[PosStatesMax << 3];
            private readonly ushort[] high = new ushort[256];

            public void Reset() { Fill(choice); Fill(low); Fill(mid); Fill(high); }

            public int Decode(RangeDecoder rc, int posState)
            {
                if (rc.Bit(choice, 0) == 0) return rc.BitTree(low, posState << 3, 3);
                if (rc.Bit(choice, 1) == 0) return 8 + rc.BitTree(mid, posState << 3, 3);
                return 16 + rc.BitTree(high, 0, 8);
            }
        }
    }

    private sealed class RangeDecoder
    {
        private readonly byte[] data;
        private int pos;
        private readonly int end;
        private uint range = 0xFFFFFFFF, code;

        public RangeDecoder(byte[] data, int start, int count)
        {
            this.data = data; pos = start; end = start + count;
            if (count < 5 || data[pos] != 0) throw new XzException("The .xz chunk does not start properly.");
            for (var i = 1; i < 5; i++) code = code << 8 | data[pos + i];
            pos += 5;
            if (code == range) throw new XzException("The .xz chunk does not start properly.");
        }

        /// <summary>All the chunk's bytes were taken and the coder ended cleanly.</summary>
        public bool Finished => pos == end && code == 0;

        private void Normalize()
        {
            if (range >= 1u << 24) return;
            if (pos >= end) throw new XzException("The .xz chunk ends before it should.");
            range <<= 8;
            code = code << 8 | data[pos++];
        }

        public int Bit(ushort[] probs, int index)
        {
            var p = probs[index];
            var bound = (range >> 11) * p;
            int bit;
            if (code < bound) { range = bound; probs[index] = (ushort)(p + ((2048 - p) >> 5)); bit = 0; }
            else { range -= bound; code -= bound; probs[index] = (ushort)(p - (p >> 5)); bit = 1; }
            Normalize();
            return bit;
        }

        public int BitTree(ushort[] probs, int offset, int bits)
        {
            var m = 1;
            for (var i = 0; i < bits; i++) m = m << 1 | Bit(probs, offset + m);
            return m - (1 << bits);
        }

        public int ReverseBitTree(ushort[] probs, int offset, int bits)
        {
            var m = 1;
            var symbol = 0;
            for (var i = 0; i < bits; i++)
            {
                var bit = Bit(probs, offset + m);
                m = m << 1 | bit;
                symbol |= bit << i;
            }
            return symbol;
        }

        public uint Direct(int bits)
        {
            uint result = 0;
            for (var i = 0; i < bits; i++)
            {
                range >>= 1;
                uint bit = 0;
                if (code >= range) { code -= range; bit = 1; }
                result = result << 1 | bit;
                Normalize();
            }
            return result;
        }
    }

    // ---- checks

    internal static class Crc32
    {
        private static readonly uint[] Table = Make();
        private static uint[] Make()
        {
            var t = new uint[256];
            for (uint i = 0; i < 256; i++)
            {
                var c = i;
                for (var k = 0; k < 8; k++) c = (c & 1) != 0 ? 0xEDB88320 ^ (c >> 1) : c >> 1;
                t[i] = c;
            }
            return t;
        }

        public static uint Compute(ReadOnlySpan<byte> data)
        {
            var c = 0xFFFFFFFFu;
            foreach (var b in data) c = Table[(c ^ b) & 0xFF] ^ (c >> 8);
            return ~c;
        }
    }

    internal static class Crc64
    {
        private static readonly ulong[] Table = Make();
        private static ulong[] Make()
        {
            var t = new ulong[256];
            for (ulong i = 0; i < 256; i++)
            {
                var c = i;
                for (var k = 0; k < 8; k++) c = (c & 1) != 0 ? 0xC96C5795D7870F42UL ^ (c >> 1) : c >> 1;
                t[i] = c;
            }
            return t;
        }

        public static ulong Compute(ReadOnlySpan<byte> data)
        {
            var c = ulong.MaxValue;
            foreach (var b in data) c = Table[(c ^ b) & 0xFF] ^ (c >> 8);
            return ~c;
        }
    }
}
