using System.Reflection;
using System.Security.Cryptography;
using System.Text.Json.Nodes;
using Perch.Keyboards.Core;
using Xunit;

namespace Perch.Keyboards.Tests;

internal static class VialFixtures
{
    public static byte[] Bytes(string name)
    {
        var assembly = typeof(VialFixtures).Assembly;
        using var stream = assembly.GetManifestResourceStream("Fixtures/vial/" + name) ?? throw new InvalidOperationException("Missing test fixture " + name);
        using var memory = new MemoryStream();
        stream.CopyTo(memory);
        return memory.ToArray();
    }

    public static string Text(string name) => System.Text.Encoding.UTF8.GetString(Bytes(name));

    public static string Sha256(byte[] data) => Convert.ToHexString(SHA256.HashData(data)).ToLowerInvariant();

    /// <summary>The Velvet's keymap as recorded: layers of rows of 16-bit codes.</summary>
    public static List<ushort[][]> VelvetKeymap()
    {
        var layers = new List<ushort[][]>();
        List<ushort[]>? rows = null;
        foreach (var raw in Text("velvet-keymap.txt").Split('\n'))
        {
            var line = raw.Trim();
            if (line.Length == 0) continue;
            if (line.StartsWith("layer", StringComparison.Ordinal)) { rows = new List<ushort[]>(); layers.Add(Array.Empty<ushort[]>()); continue; }
            rows!.Add(line.Split(' ', StringSplitOptions.RemoveEmptyEntries).Select(h => Convert.ToUInt16(h, 16)).ToArray());
            layers[^1] = rows.ToArray();
        }
        return layers;
    }
}

/// <summary>A simulated Vial keyboard (RMK or Vial-QMK firmware): answers the Vial reads, and records every packet so a test can prove nothing was written.</summary>
internal sealed class FakeVialKeyboard : IViaTransport
{
    public bool IsVial { get; set; } = true;
    public byte[] Xz { get; set; } = VialFixtures.Bytes("velvet-definition.xz");
    public ulong KeyboardId { get; set; } = 0xea4c379db209bcb9;
    public int Protocol { get; set; } = 6;
    public bool Unlocked { get; set; }
    public bool InProgress { get; set; }
    public int Counter { get; set; } = 50;
    public bool KeysHeld { get; set; }
    public int DropBlock { get; set; } = -1;
    public List<byte[]> Sent { get; } = new();
    /// <summary>Packets that change a keyboard: Vial's unlock start, lock and setting write, and VIA's set commands.</summary>
    public IEnumerable<byte[]> Writes => Sent.Where(p =>
        p[0] == 0xFE ? p[1] is 0x06 or 0x08 or 0x0B or 0x0C or 0x04 || (p[1] == 0x0D && p[2] is 0x02 or 0x04 or 0x06 or 0x08) : p[0] is 0x03 or 0x05 or 0x07 or 0x09 or 0x0F or 0x13 or 0x15);

    /// <summary>The VIA half of the keyboard (keymap, layers), for tests that read everything.</summary>
    public FakeViaKeyboard? ViaBackend { get; set; }
    /// <summary>QMK settings by qsid: the stored value as a 32-bit number, answered little-endian.</summary>
    public Dictionary<int, uint> Settings { get; } = new();
    public bool CorruptSettingWrites { get; set; }
    public List<int> SupportedSettings { get; } = new();
    /// <summary>Dynamic entries by (op group, index): the entry bytes.</summary>
    public Dictionary<(int Group, int Index), byte[]> Entries { get; } = new();
    public byte[] Counts { get; set; } = { 32, 32, 32, 0, 0 };
    public byte[] BatteryReply { get; set; } = { 0x08, 0xE8, 0x01, 0x01, 0x03, 0x55, 0x2F };
    public byte[] CapabilityReply { get; set; } = { 0x08, 0xE8, 0x02, 0x01, 0xFF, 0x00 };
    public List<(int Flat, byte[] Payload)> NativeActions { get; } = new();

    public int Rows { get; set; } = 8;
    public int Cols { get; set; } = 6;
    /// <summary>When true a VIA keycode write leaves a native action in place (a firmware that keeps two things at one position): lets a test see Perch notice.</summary>
    public bool ViaWriteKeepsNative { get; set; }
    /// <summary>The status a set of a native action answers with (0 ok, 4 refused).</summary>
    public byte NativeSetStatus { get; set; }
    /// <summary>When true a set is acknowledged but not kept.</summary>
    public bool NativeSetNotKept { get; set; }
    /// <summary>Dynamic native actions: (kind, index, field) to the bytes. Combo outputs are kind 0 field 0; morse is kind 1.</summary>
    public Dictionary<(int Kind, int Index, int Field), byte[]> DynamicActions { get; } = new();
    public Dictionary<int, int?> ComboLayers { get; } = new();

    private byte[] Ergohaven(byte[] packet)
    {
        var reply = new byte[32];
        Array.Copy(packet, reply, 32);
        var isSet = packet[0] == 0x07;
        switch (packet[2])
        {
            case 0x01: Array.Copy(BatteryReply, reply, BatteryReply.Length); break;
            case 0x02: Array.Copy(CapabilityReply, reply, CapabilityReply.Length); break;
            case 0x03 when packet[3] == 1:
            {
                var flat = (packet[4] * Rows + packet[5]) * Cols + packet[6];
                if (isSet)
                {
                    reply[4] = NativeSetStatus;
                    if (NativeSetStatus == 0 && !NativeSetNotKept)
                    {
                        NativeActions.RemoveAll(n => n.Flat == flat);
                        NativeActions.Add((flat, packet.AsSpan(8, packet[7]).ToArray()));
                    }
                    break;
                }
                var found = NativeActions.FirstOrDefault(n => n.Flat == flat);
                if (found.Payload == null) { reply[4] = 1; break; }
                reply[4] = 0; reply[5] = (byte)found.Payload.Length;
                Array.Copy(found.Payload, 0, reply, 6, found.Payload.Length);
                break;
            }
            case 0x04 when packet[3] == 1:
            {
                var cursor = packet[4] | packet[5] << 8;
                var next = NativeActions.Where(n => n.Flat >= cursor).OrderBy(n => n.Flat).Select(n => ((int, byte[])?)n).FirstOrDefault();
                if (next is not { } n2) { reply[4] = 1; break; }
                reply[4] = 0; reply[5] = (byte)n2.Item1; reply[6] = (byte)(n2.Item1 >> 8); reply[7] = (byte)n2.Item2.Length;
                Array.Copy(n2.Item2, 0, reply, 8, n2.Item2.Length);
                break;
            }
            case 0x05 when packet[3] == 1:
            {
                if (isSet)
                {
                    reply[4] = NativeSetStatus;
                    if (NativeSetStatus == 0 && !NativeSetNotKept) DynamicActions[(packet[4], packet[5], packet[6])] = packet.AsSpan(8, packet[7]).ToArray();
                    break;
                }
                if (!DynamicActions.TryGetValue((packet[4], packet[5], packet[6]), out var bytes)) { reply[4] = 1; break; }
                reply[4] = 0; reply[5] = (byte)bytes.Length;
                Array.Copy(bytes, 0, reply, 6, bytes.Length);
                break;
            }
            case 0x06 when packet[3] == 1:
            {
                var cursor = packet[4] | packet[5] << 8;
                var combos = Counts[1];
                var flats = DynamicActions.Select(d => (Flat: d.Key.Kind == 0 ? d.Key.Index : combos + d.Key.Index * 4 + d.Key.Field, Bytes: d.Value))
                    .Where(d => d.Flat >= cursor).OrderBy(d => d.Flat).ToList();
                if (flats.Count == 0) { reply[4] = 1; break; }
                reply[4] = 0; reply[5] = (byte)flats[0].Flat; reply[6] = (byte)(flats[0].Flat >> 8); reply[7] = (byte)flats[0].Bytes.Length;
                Array.Copy(flats[0].Bytes, 0, reply, 8, flats[0].Bytes.Length);
                break;
            }
            case 0x07 when packet[3] == 1:
            {
                var index = packet[4];
                if (isSet) { reply[4] = 0; ComboLayers[index] = packet[5] == 1 ? packet[6] : null; reply[7] = index; break; }
                reply[4] = 0; reply[7] = index;
                var layer = ComboLayers.GetValueOrDefault(index);
                reply[5] = (byte)(layer.HasValue ? 1 : 0); reply[6] = (byte)(layer ?? 0);
                break;
            }
            default: reply[0] = 0xFF; break;
        }
        return reply;
    }

    public byte[]? Transact(byte[] packet, int timeoutMs)
    {
        Sent.Add((byte[])packet.Clone());
        var reply = new byte[32];
        if (packet[0] is 0x07 or 0x08 && packet[1] == 0xE8 && IsVial) return Ergohaven(packet);
        if (packet[0] == 0x05 && !ViaWriteKeepsNative)
        {
            // A VIA keycode written over a key replaces whatever native action it held (what RMK's keymap does: one action per position).
            var flat = (packet[1] * Rows + packet[2]) * Cols + packet[3];
            NativeActions.RemoveAll(n => n.Flat == flat);
        }
        if (packet[0] != 0xFE && ViaBackend != null) return ViaBackend.Transact(packet, timeoutMs);
        if (packet[0] != 0xFE)
        {
            Array.Copy(packet, reply, 32);
            reply[0] = 0xFF;                       // a keyboard that does not know the command repeats it with 0xFF first
            return reply;
        }
        if (!IsVial) { Array.Copy(packet, reply, 32); reply[0] = 0xFF; return reply; }
        switch (packet[1])
        {
            case 0x00:
                BitConverter.GetBytes((uint)Protocol).CopyTo(reply, 0);
                BitConverter.GetBytes(KeyboardId).CopyTo(reply, 4);
                break;
            case 0x01:
                BitConverter.GetBytes((uint)Xz.Length).CopyTo(reply, 0);
                break;
            case 0x02:
            {
                var block = (int)BitConverter.ToUInt32(packet, 2);
                if (block == DropBlock) return null;
                var from = block * 32;
                if (from < Xz.Length) Array.Copy(Xz, from, reply, 0, Math.Min(32, Xz.Length - from));
                break;
            }
            case 0x05:
                reply[0] = (byte)(Unlocked ? 1 : 0); reply[1] = (byte)(InProgress ? 1 : 0);
                for (var i = 2; i < 32; i++) reply[i] = 0xFF;
                reply[2] = 1; reply[3] = 3; reply[4] = 1; reply[5] = 4;
                break;
            case 0x06:
                InProgress = true; Counter = 50;
                break;
            case 0x07:
                if (InProgress && KeysHeld && --Counter <= 0) { Unlocked = true; InProgress = false; }
                reply[0] = (byte)(Unlocked ? 1 : 0); reply[1] = (byte)(InProgress ? 1 : 0); reply[2] = (byte)Counter;
                break;
            case 0x08:
                Unlocked = false; InProgress = false;
                break;
            case 0x0D:
                if (packet[2] == 0x00) { Array.Copy(Counts, reply, Counts.Length); break; }
                {
                    var group = (packet[2] - 1) / 2;
                    var isSet = packet[2] % 2 == 0;
                    var size = group == 3 ? 6 : 10;
                    if (isSet) { Entries[(group, packet[3])] = packet.AsSpan(4, size).ToArray(); reply[0] = 0; }
                    else { reply[0] = 0; var e = Entries.GetValueOrDefault((group, packet[3])) ?? new byte[size]; Array.Copy(e, 0, reply, 1, size); }
                }
                break;
            case 0x0A:
            {
                var qsid = packet[2] | packet[3] << 8;
                if (!Settings.TryGetValue(qsid, out var stored) && qsid != 121) { reply[0] = 1; break; }
                if (qsid == 121 && !Settings.ContainsKey(qsid)) stored = 400;
                reply[0] = 0; BitConverter.GetBytes(stored).CopyTo(reply, 1);
                break;
            }
            case 0x09:
            {
                // 15 ids a page, those greater than the one asked for, ended by 0xFFFF.
                var after = packet[2] | packet[3] << 8;
                var page = SupportedSettings.Where(q => q > after).OrderBy(q => q).Take(15).ToList();
                for (var i = 0; i < 32; i++) reply[i] = 0xFF;
                for (var i = 0; i < page.Count; i++) { reply[i * 2] = (byte)page[i]; reply[i * 2 + 1] = (byte)(page[i] >> 8); }
                break;
            }
            case 0x0B:
            {
                var qsid = packet[2] | packet[3] << 8;
                var value = BitConverter.ToUInt32(packet, 4);
                Settings[qsid] = CorruptSettingWrites ? value ^ 1 : value;
                reply[0] = 0;
                break;
            }
            default:
                Array.Copy(packet, reply, 32); reply[0] = 0xFF;
                break;
        }
        return reply;
    }
}

public class XzTests
{
    private const string TextSha = "24c4c9ad34cb376cb9eebd0394e323d012e090d20dab6f371daf84f05b88fc93";
    private const string RandomSha = "688c7d583b9701cfd05584cff6da0963ae0b57bef921f4fb32c1191aa132ba46";

    [Fact]
    public void TheVelvetsDefinitionDecodesToTheSameJson()
    {
        var decoded = Xz.Decode(VialFixtures.Bytes("velvet-definition.xz"));
        // Vial stores the JSON minified; the fixture file beside it is the same document, indented.
        Assert.Equal("12d229eae1c8be68b381136cc5eb2b28a116899ede50bc732284bd5eb75d589f", VialFixtures.Sha256(decoded));
        Assert.True(JsonNode.DeepEquals(JsonNode.Parse(decoded), JsonNode.Parse(VialFixtures.Bytes("velvet-definition.json"))));
        Assert.Equal((byte)'{', decoded[0]);
    }

    [Theory]
    [InlineData("text-crc32.xz")]
    [InlineData("text-none.xz")]
    [InlineData("text-sha256.xz")]
    public void AllTheChecksDecode(string file)
    {
        Assert.Equal(TextSha, VialFixtures.Sha256(Xz.Decode(VialFixtures.Bytes(file))));
    }

    [Fact]
    public void IncompressibleDataDecodesFromUncompressedChunks()
    {
        Assert.Equal(RandomSha, VialFixtures.Sha256(Xz.Decode(VialFixtures.Bytes("random-crc64.xz"))));
    }

    [Fact]
    public void ADamagedStreamIsRefusedNotGuessed()
    {
        var good = VialFixtures.Bytes("velvet-definition.xz");
        for (var at = 12; at < good.Length - 12; at += 37)
        {
            var bad = (byte[])good.Clone();
            bad[at] ^= 0x55;
            Assert.Null(Xz.TryDecode(bad));
        }
        Assert.Null(Xz.TryDecode(good.AsSpan(0, good.Length - 5).ToArray()));
        Assert.Null(Xz.TryDecode(good.AsSpan(0, 40).ToArray()));
        Assert.Null(Xz.TryDecode(new byte[] { 1, 2, 3 }));
        Assert.Null(Xz.TryDecode(Array.Empty<byte>()));
    }

    [Fact]
    public void ABadCheckIsRefused()
    {
        var bad = VialFixtures.Bytes("text-crc32.xz");
        bad[bad.Length - 12 - 8 - 4 - 4 - 1 - 4] ^= 0xFF;     // somewhere in the block's check or index: either way the stream must not pass
        Assert.Null(Xz.TryDecode(bad));
    }

    [Fact]
    public void OutputLargerThanTheLimitIsRefused()
    {
        Assert.Throws<XzException>(() => Xz.Decode(VialFixtures.Bytes("text-crc32.xz"), 1000));
        Assert.True(Xz.LooksLikeXz(VialFixtures.Bytes("velvet-definition.xz")));
        Assert.False(Xz.LooksLikeXz(new byte[] { 0x7B, 0x7D }));
    }
}

public class VialProtocolTests
{
    [Fact]
    public void RequestsAreTheDocumentedBytes()
    {
        Assert.Equal(32, Vial.RequestKeyboardId().Length);
        Assert.Equal(new byte[] { 0xFE, 0x00 }, Vial.RequestKeyboardId().Take(2));
        Assert.Equal(new byte[] { 0xFE, 0x01 }, Vial.RequestDefinitionSize().Take(2));
        Assert.Equal(new byte[] { 0xFE, 0x02, 0x03, 0x00, 0x00, 0x00 }, Vial.RequestDefinitionBlock(3).Take(6));
        Assert.Equal(new byte[] { 0xFE, 0x02, 0x01, 0x02, 0x00, 0x00 }, Vial.RequestDefinitionBlock(0x201).Take(6));
        Assert.Equal(new byte[] { 0xFE, 0x05 }, Vial.RequestUnlockStatus().Take(2));
        Assert.Equal(new byte[] { 0xFE, 0x07 }, Vial.RequestUnlockPoll().Take(2));
        Assert.Equal(new byte[] { 0xFE, 0x0D, 0x00 }, Vial.RequestDynamicCounts().Take(3));
        Assert.Equal(new byte[] { 0xFE, 0x0A, 0x4E, 0x01 }, Vial.RequestSetting(334).Take(4));
        Assert.Equal(new byte[] { 0xFE, 0x06 }, Vial.RequestUnlockStart().Take(2));
        Assert.Equal(new byte[] { 0xFE, 0x08 }, Vial.RequestLock().Take(2));
        Assert.Equal(new byte[] { 0xFE, 0x0B, 0x4E, 0x01, 0x34, 0x12 }, Vial.RequestSetSetting(334, 0x1234, 2).Take(6));
        Assert.Throws<ArgumentOutOfRangeException>(() => Vial.RequestSetSetting(1, 1, 3));
    }

    [Fact]
    public void TheVelvetsKeyboardIdReplyReads()
    {
        // Recorded: protocol 6, then the id ea4c379db209bcb9 as a little-endian u64.
        var reply = new byte[32];
        new byte[] { 0x06, 0, 0, 0, 0xb9, 0xbc, 0x09, 0xb2, 0x9d, 0x37, 0x4c, 0xea }.CopyTo(reply, 0);
        var id = Vial.ParseKeyboardId(reply);
        Assert.NotNull(id);
        Assert.Equal(6, id!.Protocol);
        Assert.Equal("ea4c379db209bcb9", id.KeyboardIdHex);
    }

    [Fact]
    public void APlainViaKeyboardIsNotVial()
    {
        var unhandled = Vial.RequestKeyboardId();
        unhandled[0] = 0xFF;
        Assert.Null(Vial.ParseKeyboardId(unhandled));
        Assert.Null(Vial.ParseKeyboardId(Vial.RequestKeyboardId()));        // the request echoed back
        Assert.Null(Vial.ParseKeyboardId(new byte[32]));                    // zeroes
        Assert.Null(Vial.ParseKeyboardId(null));
        Assert.Null(Vial.ParseKeyboardId(new byte[5]));
        var noId = new byte[32]; noId[0] = 6;
        Assert.Null(Vial.ParseKeyboardId(noId));
    }

    [Fact]
    public void TheDefinitionSizeAndBlocks()
    {
        var size = new byte[32]; new byte[] { 0x9C, 0x04, 0, 0 }.CopyTo(size, 0);
        Assert.Equal(1180, Vial.ParseDefinitionSize(size));
        Assert.Equal(37, Vial.BlockCount(1180));
        Assert.Equal(1, Vial.BlockCount(32));
        Assert.Equal(2, Vial.BlockCount(33));
        Assert.Null(Vial.ParseDefinitionSize(new byte[32]));                // zero
        var huge = new byte[32]; new byte[] { 0xFF, 0xFF, 0xFF, 0x7F }.CopyTo(huge, 0);
        Assert.Null(Vial.ParseDefinitionSize(huge));
        Assert.Null(Vial.ParseDefinitionSize(null));
    }

    [Fact]
    public void BlocksAssembleIntoTheDefinition()
    {
        var xz = VialFixtures.Bytes("velvet-definition.xz");
        var blocks = new List<byte[]>();
        for (var i = 0; i < Vial.BlockCount(xz.Length); i++)
        {
            var b = new byte[32];
            Array.Copy(xz, i * 32, b, 0, Math.Min(32, xz.Length - i * 32));
            blocks.Add(b);
        }
        Assert.Equal(xz, Vial.AssembleDefinition(xz.Length, blocks));
        Assert.Null(Vial.AssembleDefinition(xz.Length, blocks.Take(blocks.Count - 1).ToList()));
        blocks[3] = new byte[10];
        Assert.Null(Vial.AssembleDefinition(xz.Length, blocks));
    }

    [Fact]
    public void TheVelvetsLockedStatusReads()
    {
        // Recorded: locked, no unlock under way, unlock keys (1,3) and (1,4), then 0xFF.
        var reply = Enumerable.Repeat((byte)0xFF, 32).ToArray();
        reply[0] = 0; reply[1] = 0; reply[2] = 1; reply[3] = 3; reply[4] = 1; reply[5] = 4;
        var status = Vial.ParseLockStatus(reply);
        Assert.NotNull(status);
        Assert.False(status!.Unlocked);
        Assert.False(status.InProgress);
        Assert.Equal(new[] { new VialKeyPosition(1, 3), new VialKeyPosition(1, 4) }, status.UnlockKeys);

        reply[0] = 1;
        Assert.True(Vial.ParseLockStatus(reply)!.Unlocked);
        Assert.Null(Vial.ParseLockStatus(new byte[] { 7, 0 }));
        Assert.Null(Vial.ParseLockStatus(null));
    }

    [Fact]
    public void AnUnlockPollReads()
    {
        var poll = Vial.ParseUnlockPoll(new byte[] { 0, 1, 37 });
        Assert.Equal(new VialUnlockPoll(false, true, 37), poll);
        Assert.True(Vial.ParseUnlockPoll(new byte[] { 1, 0, 0 })!.Unlocked);
        Assert.Null(Vial.ParseUnlockPoll(new byte[] { 0, 1 }));
        Assert.Null(Vial.ParseUnlockPoll(new byte[] { 9, 9, 9 }));
    }

    [Fact]
    public void TheVelvetsDynamicEntryCountsRead()
    {
        var reply = new byte[32]; reply[0] = 32; reply[1] = 32; reply[2] = 32;
        Assert.Equal(new VialDynamicCounts(32, 32, 32, 0, 0), Vial.ParseDynamicCounts(reply));
        Assert.Null(Vial.ParseDynamicCounts(new byte[3]));
    }

    [Fact]
    public void ASettingReplyReadsLittleEndian()
    {
        var reply = new byte[32]; reply[0] = 0; reply[1] = 0x90; reply[2] = 0x01;
        Assert.Equal(new VialSettingValue(0, 400), Vial.ParseSetting(reply, 2));
        Assert.Equal(0x90, Vial.ParseSetting(reply, 1)!.Value);
        Assert.Equal(400, Vial.ParseSetting(reply, 4)!.Value);
        reply[0] = 1;
        Assert.False(Vial.ParseSetting(reply, 2)!.Ok);
        Assert.Null(Vial.ParseSetting(new byte[2], 4));
        Assert.Null(Vial.ParseSetting(reply, 3));
    }

    [Fact]
    public void ViaRepliesAreMatchedForVialCommandsWithoutAnEcho()
    {
        // The reply to FE 00 starts with the protocol number, not 0xFE, and must still be accepted as the answer.
        var reply = new byte[32]; reply[0] = 6;
        Assert.True(Via.IsReply(reply, Vial.RequestKeyboardId()));
        // ... while VIA's own commands keep their strict matching.
        Assert.False(Via.IsReply(reply, Via.RequestLayerCount()));
    }

    [Fact]
    public void WritesAreRefusedOnlyForALockedVialKeyboard()
    {
        Assert.NotNull(Vial.WriteRefusal(true, false));
        Assert.StartsWith("Unlock the keyboard first", Vial.WriteRefusal(true, false));
        Assert.Null(Vial.WriteRefusal(true, true));
        Assert.Null(Vial.WriteRefusal(false, false));           // a plain VIA keyboard has no lock
        Assert.Null(Vial.WriteRefusal(false, true));
    }
}

public class VialDefinitionTests
{
    private static VialDefinition Velvet() => VialDefinition.Parse(VialFixtures.Bytes("velvet-definition.json"));

    [Fact]
    public void TheVelvetParsesIntoAViaDefinition()
    {
        var def = Velvet();
        Assert.Equal("Ergohaven Velvet", def.Via.Name);
        Assert.Equal((8, 6), (def.Via.MatrixRows, def.Via.MatrixCols));
        Assert.Equal(0xE126, def.Via.VendorId);
        Assert.Equal(0x00BE, def.Via.ProductId);
        Assert.Equal(46, def.Via.VisibleKeys(new[] { 0 }).Count);                 // 8 x 6 less the two positions a trackball takes
        Assert.Equal(13, def.Via.CustomKeycodes.Count);
        Assert.Equal("BT0", def.Via.CustomKeycodes[0].Name);
        Assert.Equal("EH_TXT", def.Via.CustomKeycodes[12].Name);
        Assert.Single(def.Via.Labels);
        Assert.Equal("Right trackball instead of key", def.Via.Labels[0].Name);
        Assert.Equal(0, def.Via.EncoderCount);
    }

    [Fact]
    public void TheVelvetKeepsItsExtras()
    {
        var x = Velvet().Extras;
        Assert.Equal("Ergohaven", x.Manufacturer);
        Assert.Equal("RMK", x.Firmware.Name);
        Assert.Equal("0.2.0", x.Firmware.Version);
        Assert.Equal("RMK 0.2.0", x.FirmwareText);
        Assert.True(x.Entropy.BatteryHalves);
        Assert.Equal(new[] { "time", "media" }, x.Entropy.LiveFeatures);
        Assert.Equal("velvet-qube", x.Entropy.FirmwareUpdateAsset);
        Assert.Equal(2, x.Settings.Count);
        Assert.Equal(new[] { "Trackball", "Auto layer" }, x.Settings.Select(g => g.Name));
        Assert.Equal(13, x.Settings[0].Fields.Count);
        Assert.Equal(6, x.Settings[1].Fields.Count);
        var enabled = x.Settings[0].Fields[0];
        Assert.Equal((VialSettingType.Boolean, 334, 0, 0), (enabled.Type, enabled.Qsid, enabled.Bit, enabled.LayoutOption));
        var mode = x.Settings[0].Fields[1];
        Assert.Equal(VialSettingType.Select, mode.Type);
        Assert.Equal(new[] { "Normal", "Sniper", "Scroll", "Text" }, mode.Variants);
        var sens = x.Settings[0].Fields[4];
        Assert.Equal((VialSettingType.Integer, 128, 1L, 255L, 1), (sens.Type, sens.Qsid, sens.Min, sens.Max, sens.Width));
    }

    [Fact]
    public void TheDefinitionComesStraightOutOfTheKeyboardsXz()
    {
        var fromXz = VialDefinition.FromXz(VialFixtures.Bytes("velvet-definition.xz"), out var json);
        Assert.Equal("Ergohaven Velvet", fromXz.Via.Name);
        Assert.Equal(46, fromXz.Via.VisibleKeys(new[] { 0 }).Count);
        Assert.Equal(2, fromXz.Extras.Settings.Count);
        Assert.Equal(3847, json.Length);
    }

    [Fact]
    public void AViaDefinitionWithoutVialPartsHasEmptyExtras()
    {
        var json = System.Text.Encoding.UTF8.GetBytes("{\"name\":\"X\",\"vendorId\":\"0x1\",\"productId\":\"0x2\",\"matrix\":{\"rows\":1,\"cols\":1},\"layouts\":{\"keymap\":[[\"0,0\"]]}}");
        var def = VialDefinition.Parse(json);
        Assert.Empty(def.Extras.Settings);
        Assert.Null(def.Extras.FirmwareText);
        Assert.False(def.Extras.Entropy.BatteryHalves);
    }

    [Fact]
    public void TheCacheFileNameCarriesTheKeyboardId()
    {
        Assert.Equal("vial-e126-00be-ea4c379db209bcb9.json", VialCache.FileName(0xE126, 0x00BE, 0xea4c379db209bcb9));
        Assert.NotEqual(VialCache.FileName(0xE126, 0x00BE, 1), VialCache.FileName(0xE126, 0x00BE, 2));
        Assert.True(VialCache.IsCacheFile("vial-e126-00be-ea4c379db209bcb9.json"));
        Assert.False(VialCache.IsCacheFile("e126-00be.json"));
    }
}

public class VialKeycodeTests
{
    private static VialDefinition Velvet() => VialDefinition.Parse(VialFixtures.Bytes("velvet-definition.json"));

    [Fact]
    public void KnownCodesFromTheVelvetsKeymapHaveTheRightMeaning()
    {
        Assert.Equal("MO 1", QmkKeycode.Label(0x5221).Main);
        Assert.Equal(KeyKind.Layer, QmkKeycode.Label(0x5221).Kind);
        Assert.Equal(KeyKind.Quantum, QmkKeycode.Label(0x7C00).Kind);
        Assert.Equal("Boot", QmkKeycode.Label(0x7C00).Main);
        Assert.Contains((ushort)0x7C00, QmkKeycode.Hazardous);
        Assert.Equal(QmkKeycode.CustomBase, (ushort)0x7E00);
        Assert.Equal("Alt+←", QmkKeycode.Label(0x0450).Main);
        Assert.Equal("Alt+→", QmkKeycode.Label(0x044F).Main);
        Assert.Equal("Shift+1", QmkKeycode.Label(0x021E).Main);
        Assert.Equal("Btn 1", QmkKeycode.Label(0x00D1).Main);
        Assert.Equal("Vol +", QmkKeycode.Label(0x00A9).Main);
    }

    [Fact]
    public void EveryCodeInTheVelvetsKeymapHasASensibleLabel()
    {
        var def = Velvet();
        var custom = def.Via.CustomKeycodes.Select(c => c.ShortName ?? c.Name).ToList();
        var seen = VialFixtures.VelvetKeymap().SelectMany(l => l.SelectMany(r => r)).Distinct().ToList();
        Assert.True(seen.Count > 100);
        foreach (var code in seen)
        {
            var label = QmkKeycode.Label(code, custom);
            Assert.NotEqual(KeyKind.Unknown, label.Kind);
            Assert.False(label.Main.StartsWith("0x", StringComparison.Ordinal), $"0x{code:x4} is drawn as {label.Main}");
            if (code != 0) Assert.False(string.IsNullOrWhiteSpace(label.Main), $"0x{code:x4} has no label");
            Assert.False(QmkKeycode.Detail(code).StartsWith("Keycode 0x", StringComparison.Ordinal), $"0x{code:x4} has no description");
        }
    }

    [Fact]
    public void EveryCodeInTheVelvetsKeymapHasAVialStyleName()
    {
        foreach (var code in VialFixtures.VelvetKeymap().SelectMany(l => l.SelectMany(r => r)).Distinct())
        {
            var name = ViaKeycodeNames.Name(code);
            Assert.False(name.StartsWith("0x", StringComparison.Ordinal), $"0x{code:x4} has no name");
            Assert.Equal(code, ViaKeycodeNames.Code(name));
        }
        Assert.Equal("MO(1)", ViaKeycodeNames.Name(0x5221));
        Assert.Equal("CUSTOM(0)", ViaKeycodeNames.Name(0x7E00));
    }

    [Fact]
    public void TheCustomKeycodesAppearByNameAtTheirCodes()
    {
        var def = Velvet();
        var short1 = def.Via.CustomKeycodes.Select(c => c.ShortName ?? c.Name).ToList();
        Assert.Equal("BT0", QmkKeycode.Label(0x7E00, short1).Main);
        Assert.Equal(KeyKind.Custom, QmkKeycode.Label(0x7E00, short1).Kind);
        var detail = def.Via.CustomKeycodes.Select(c => (c.Name, c.Title)).ToList();
        Assert.Equal("Bluetooth Channel 0", QmkKeycode.Detail(0x7E00, detail));
        Assert.Equal("Set trackball to text mode", QmkKeycode.Detail(0x7E0C, detail));
        var groups = QmkKeycode.Groups(16, 16, def.Via.CustomKeycodes.Select(c => (c.Name, (string?)c.ShortName, (string?)c.Title)).ToList());
        var mine = groups.Single(g => g.Title == "This keyboard");
        Assert.Equal(13, mine.Items.Count);
        Assert.Equal((ushort)0x7E00, mine.Items[0].Code);
        Assert.Equal((ushort)0x7E0C, mine.Items[12].Code);
    }

    [Fact]
    public void EveryCodeInTheVelvetsKeymapIsAnImportedCodeTheKeyboardReallyUses()
    {
        // The keymap has 16 layers of 8 x 6 and the definition's matrix is the same size.
        var layers = VialFixtures.VelvetKeymap();
        Assert.Equal(16, layers.Count);
        Assert.All(layers, l => { Assert.Equal(8, l.Length); Assert.All(l, r => Assert.Equal(6, r.Length)); });
        var def = Velvet();
        var keymap = new ViaKeymap(16, def.Via.MatrixRows, def.Via.MatrixCols, layers.SelectMany(l => l.SelectMany(r => r)).ToArray());
        Assert.Equal((ushort)0x5221, keymap.Code(0, 3, 5));
        Assert.Equal((ushort)0x5222, keymap.Code(0, 7, 0));
        Assert.Equal((ushort)0x0029, keymap.Code(0, 0, 0));
        // The bytes the keyboard sends read back into the same keymap.
        Assert.Equal(keymap, ViaKeymap.FromBytes(16, 8, 6, keymap.ToBytes()));
    }
}

public class VialUnlockTests
{
    private static readonly VialKeyPosition[] Keys = { new(1, 3), new(1, 4) };

    [Fact]
    public void ItGoesFromIdleThroughStartedAndPollingToUnlocked()
    {
        var m = new VialUnlockMachine();
        Assert.Equal(VialUnlockPhase.Idle, m.Phase);
        Assert.True(m.Begin(Keys));
        Assert.Equal(VialUnlockPhase.Started, m.Phase);
        Assert.Equal(Keys, m.Keys);
        m.StartSent();
        Assert.Equal(VialUnlockPhase.Polling, m.Phase);
        m.OnPoll(new VialUnlockPoll(false, true, 50), TimeSpan.FromMilliseconds(200));
        Assert.Equal(0, m.Progress);
        m.OnPoll(new VialUnlockPoll(false, true, 25), TimeSpan.FromSeconds(5));
        Assert.Equal(0.5, m.Progress, 3);
        m.OnPoll(new VialUnlockPoll(false, true, 50), TimeSpan.FromSeconds(6));      // keys let go: the countdown resets
        Assert.Equal(0, m.Progress, 3);
        m.OnPoll(new VialUnlockPoll(true, false, 0), TimeSpan.FromSeconds(9));
        Assert.Equal(VialUnlockPhase.Unlocked, m.Phase);
        Assert.Equal(1, m.Progress);
        Assert.False(m.IsActive);
    }

    [Fact]
    public void ItFailsAfterSixtySeconds()
    {
        var m = new VialUnlockMachine();
        m.Begin(Keys); m.StartSent();
        m.OnPoll(new VialUnlockPoll(false, true, 50), TimeSpan.FromSeconds(59));
        Assert.Equal(VialUnlockPhase.Polling, m.Phase);
        m.OnPoll(new VialUnlockPoll(false, true, 50), TimeSpan.FromSeconds(60));
        Assert.Equal(VialUnlockPhase.Failed, m.Phase);
        Assert.NotNull(m.FailureReason);
    }

    [Fact]
    public void ItFailsWhenTheKeyboardStopsWaiting()
    {
        var m = new VialUnlockMachine();
        m.Begin(Keys); m.StartSent();
        m.OnPoll(new VialUnlockPoll(false, false, 0), TimeSpan.FromSeconds(1));
        Assert.Equal(VialUnlockPhase.Failed, m.Phase);
    }

    [Fact]
    public void ItFailsWhenTheKeyboardGoesSilent()
    {
        var m = new VialUnlockMachine();
        m.Begin(Keys); m.StartSent();
        for (var i = 0; i < VialUnlockMachine.MaxMissedPolls - 1; i++) m.OnNoAnswer(TimeSpan.FromSeconds(i));
        Assert.Equal(VialUnlockPhase.Polling, m.Phase);
        m.OnPoll(new VialUnlockPoll(false, true, 50), TimeSpan.FromSeconds(3));      // an answer resets the count
        for (var i = 0; i < VialUnlockMachine.MaxMissedPolls; i++) m.OnNoAnswer(TimeSpan.FromSeconds(4 + i));
        Assert.Equal(VialUnlockPhase.Failed, m.Phase);
        Assert.Contains("stopped answering", m.FailureReason);
    }

    [Fact]
    public void CancelAndRestart()
    {
        var m = new VialUnlockMachine();
        m.Begin(Keys); m.StartSent();
        Assert.False(m.Begin(Keys));                    // already under way
        m.Cancel();
        Assert.Equal(VialUnlockPhase.Idle, m.Phase);
        m.Begin(Keys); m.StartFailed("no answer");
        Assert.Equal(VialUnlockPhase.Failed, m.Phase);
        Assert.True(m.Begin(Keys));                     // a failed unlock can be tried again
        Assert.Null(m.FailureReason);
    }

    [Fact]
    public void ALockStatusReadOutsideAnUnlockIsTaken_ButNotDuringOne()
    {
        var m = new VialUnlockMachine();
        m.OnLockStatus(true);
        Assert.Equal(VialUnlockPhase.Unlocked, m.Phase);
        m.OnLockStatus(false);
        Assert.Equal(VialUnlockPhase.Idle, m.Phase);
        m.Begin(Keys); m.StartSent();
        m.OnLockStatus(false);
        Assert.Equal(VialUnlockPhase.Polling, m.Phase);
        m.OnPoll(new VialUnlockPoll(true, false, 0), TimeSpan.Zero);
        m.OnLockStatus(false);                          // the keyboard locked itself again
        Assert.Equal(VialUnlockPhase.Idle, m.Phase);
    }

    [Fact]
    public void PollsBeforeTheStartIsSentAreIgnored()
    {
        var m = new VialUnlockMachine();
        m.Begin(Keys);
        m.OnPoll(new VialUnlockPoll(true, false, 0), TimeSpan.Zero);
        Assert.Equal(VialUnlockPhase.Started, m.Phase);
    }
}

public class VialSessionTests
{
    private static (VialSession Vial, FakeVialKeyboard Keyboard) Make(Action<FakeVialKeyboard>? tweak = null)
    {
        var keyboard = new FakeVialKeyboard();
        tweak?.Invoke(keyboard);
        return (new VialSession(new ViaSession(keyboard)), keyboard);
    }

    [Fact]
    public void AVialKeyboardIsRecognisedAndItsDefinitionRead()
    {
        var (vial, keyboard) = Make();
        var id = vial.Probe();
        Assert.Equal(6, id!.Protocol);
        Assert.Equal("ea4c379db209bcb9", id.KeyboardIdHex);
        var progress = new List<double>();
        var read = vial.ReadDefinition(id, out var problem, progress.Add);
        Assert.Null(problem);
        Assert.NotNull(read);
        Assert.Equal("Ergohaven Velvet", read!.Definition.Via.Name);
        Assert.Equal(13, read.Definition.Via.CustomKeycodes.Count);
        Assert.Equal(1180, read.CompressedDefinition.Length);
        Assert.Equal(37, progress.Count);
        Assert.Equal(1.0, progress[^1]);
        Assert.Empty(keyboard.Writes);
    }

    [Fact]
    public void APlainViaKeyboardIsNotVial()
    {
        var (vial, keyboard) = Make(k => k.IsVial = false);
        Assert.Null(vial.Probe());
        Assert.Empty(keyboard.Writes);
    }

    [Fact]
    public void ASilentKeyboardIsNotVialEither()
    {
        var session = new VialSession(new ViaSession(new SilentTransport()));
        Assert.Null(session.Probe());
    }

    private sealed class SilentTransport : IViaTransport { public byte[]? Transact(byte[] packet, int timeoutMs) => null; }

    [Fact]
    public void AFailedReadReportsWhyAndReturnsNothing()
    {
        var (vial, _) = Make(k => k.DropBlock = 10);
        var read = vial.ReadDefinition(new VialIdentity(6, 1), out var problem);
        Assert.Null(read);
        Assert.Contains("block 11 of 37", problem);

        var (vial2, _) = Make(k => k.Xz = new byte[100]);
        Assert.Null(vial2.ReadDefinition(new VialIdentity(6, 1), out var problem2));
        Assert.Contains("could not be unpacked", problem2);

        var (vial3, _) = Make(k => k.Xz = Xz3());
        Assert.Null(vial3.ReadDefinition(new VialIdentity(6, 1), out var problem3));
        Assert.Contains("could not be used", problem3);
    }

    // A valid .xz whose content is JSON that is not a definition.
    private static byte[] Xz3() => VialFixtures.Bytes("text-crc32.xz");

    [Fact]
    public void ReadingTheLockStateAndCountsWritesNothing()
    {
        var (vial, keyboard) = Make();
        var status = vial.ReadLockStatus();
        Assert.False(status!.Unlocked);
        Assert.Equal(new VialKeyPosition(1, 3), status.UnlockKeys[0]);
        Assert.Equal(32, vial.ReadDynamicCounts()!.TapDance);
        Assert.Equal(400, vial.ReadSetting(121, 2)!.Value);
        Assert.Empty(keyboard.Writes);
    }

    [Fact]
    public void UnlockingAndLockingSendExactlyTheCommandsAsked()
    {
        var (vial, keyboard) = Make(k => k.KeysHeld = true);
        Assert.True(vial.StartUnlock());
        var machine = new VialUnlockMachine();
        machine.Begin(vial.ReadLockStatus()!.UnlockKeys);
        machine.StartSent();
        var polls = 0;
        while (machine.IsActive && polls < 200)
        {
            var poll = vial.PollUnlock();
            if (poll == null) machine.OnNoAnswer(TimeSpan.FromMilliseconds(polls * 200)); else machine.OnPoll(poll, TimeSpan.FromMilliseconds(polls * 200));
            polls++;
        }
        Assert.Equal(VialUnlockPhase.Unlocked, machine.Phase);
        Assert.Equal(50, polls);
        Assert.True(keyboard.Unlocked);
        Assert.True(vial.Lock());
        Assert.False(keyboard.Unlocked);
        // The only writes are the unlock start and the lock.
        Assert.Equal(new byte[] { 0x06, 0x08 }, keyboard.Writes.Select(w => w[1]));
    }
}

public class VialLockedWriteTests
{
    private static (FakeViaKeyboard Keyboard, ViaSession Session, ViaDeviceState State) Rig()
    {
        var k = new FakeViaKeyboard(4, 5, 16);
        var s = new ViaSession(k) { DefaultTimeoutMs = 20 };
        return (k, s, s.ReadState(5, 16, 0));
    }

    [Fact]
    public void ALockedVialKeyboardIsNeverWrittenTo()
    {
        var (k, s, state) = Rig();
        state.LockedReason = Vial.LockedMessage;
        var key = s.SetKey(state, 0, 0, 0, 0x0004);
        Assert.False(key.Ok);
        Assert.StartsWith("Unlock the keyboard first", key.Message);
        Assert.False(s.SetEncoder(state, 1, 0, 0, true, 0x0004).Ok);
        Assert.False(s.SetLayoutOptions(state, ViaDefinition.Parse(DefinitionLocator.Bundled(0x4F57, 0x4110)!), new[] { 0, 0, 0, 0 }).Ok);
        Assert.False(s.WriteMacros(state, new List<IReadOnlyList<MacroAction>>()).Ok);
        Assert.Empty(k.Writes);
    }

    [Fact]
    public void OnceUnlockedTheSameWriteGoesThrough()
    {
        var (k, s, state) = Rig();
        state.LockedReason = Vial.LockedMessage;
        Assert.False(s.SetKey(state, 0, 0, 0, 0x0004).Ok);
        state.LockedReason = null;
        Assert.True(s.SetKey(state, 0, 0, 0, 0x0005).Ok);
        Assert.Single(k.Writes);
        Assert.Equal((ushort)0x0005, k.KeyCode(0, 0, 0));
    }

    [Fact]
    public void APlainViaKeyboardIsNotRefused()
    {
        var (k, s, state) = Rig();
        Assert.Null(state.LockedReason);
        Assert.Null(state.WriteRefusal);
        Assert.True(s.SetKey(state, 1, 2, 3, 0x0006).Ok);
        Assert.Single(k.Writes);
    }

    [Fact]
    public void AKeyboardNotConfirmedStaysRefusedForItsOwnReason()
    {
        var (_, s, state) = Rig();
        state.WriteBlockedReason = "The keyboard did not report its layout option.";
        state.LockedReason = Vial.LockedMessage;
        Assert.Equal("The keyboard did not report its layout option.", state.WriteRefusal);
        Assert.False(s.SetKey(state, 0, 0, 0, 0x0004).Ok);
    }
}
