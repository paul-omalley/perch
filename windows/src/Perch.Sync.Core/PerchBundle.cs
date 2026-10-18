using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using System.Text.Json.Nodes;

namespace Perch.Sync.Core;

/// <summary>The text of one keyboard's macros. Macros can hold passwords, so they only ever leave Perch inside a backup sealed with a passphrase.</summary>
public sealed class MacroBlob : IEquatable<MacroBlob>
{
    public int Count { get; }
    public byte[] Data { get; }
    public MacroBlob(int count, byte[] data) { Count = count; Data = data; }
    public bool Equals(MacroBlob? other) => other != null && Count == other.Count && Data.AsSpan().SequenceEqual(other.Data);
    public override bool Equals(object? obj) => Equals(obj as MacroBlob);
    public override int GetHashCode() => HashCode.Combine(Count, Data.Length);
}

public enum BackupErrorKind { NotABackup, NewerFormat, TooLarge, WrongPassphrase, NeedsPassphrase, NoMacros, Damaged }

/// <summary>Why a backup could not be read or opened. The messages are the Mac's.</summary>
public sealed class BackupException : Exception
{
    public BackupErrorKind Kind { get; }
    public int Version { get; }
    public string? Detail { get; }

    public BackupException(BackupErrorKind kind, string? detail = null, int version = 0) : base(Describe(kind, detail, version))
    {
        Kind = kind; Detail = detail; Version = version;
    }

    private static string Describe(BackupErrorKind kind, string? detail, int version) => kind switch
    {
        BackupErrorKind.NotABackup => "That file is not a Perch backup.",
        BackupErrorKind.NewerFormat => $"That backup was made by a newer Perch (format {version}). Update Perch to read it.",
        BackupErrorKind.TooLarge => "That file is too large to be a Perch backup.",
        BackupErrorKind.WrongPassphrase => "That passphrase did not open the macros in this backup.",
        BackupErrorKind.NeedsPassphrase => "This backup holds sealed macros. Enter its passphrase to include them.",
        BackupErrorKind.NoMacros => "This backup has no macros.",
        _ => $"That backup is damaged: {detail}",
    };
}

/// <summary>
/// A backup file: plain, readable JSON that is byte-compatible with the Mac's <c>.perch</c> files. It carries the items sync carries.
/// Macros are included only when a passphrase seals them: PBKDF2-HMAC-SHA256 (32-byte key, 16-byte salt, 600000 rounds), then AES-256-GCM
/// with a 12-byte nonce, the box stored as nonce + ciphertext + 16-byte tag (CryptoKit's "combined" form), and
/// <c>"perch-backup/macros/1" + salt</c> as the authenticated data.
/// </summary>
public sealed class PerchBundle
{
    public const string FormatName = "perch-backup";
    public const int CurrentSchema = 1;
    public const int MaximumBytes = 8 * 1024 * 1024;
    public const int DefaultIterations = 600_000;
    public const string KdfName = "pbkdf2-hmac-sha256";
    private const int NonceSize = 12, TagSize = 16, SaltSize = 16;

    public sealed class Sealed
    {
        public string Kdf { get; set; } = KdfName;
        public int Iterations { get; set; }
        public byte[] Salt { get; set; } = Array.Empty<byte>();
        public byte[] Box { get; set; } = Array.Empty<byte>();
    }

    public string Format { get; private set; } = FormatName;
    public int SchemaVersion { get; private set; } = CurrentSchema;
    public DateTimeOffset CreatedAt { get; private set; }
    public string AppVersion { get; private set; } = "";
    public string Host { get; private set; } = "";
    public Dictionary<string, JsonElement> Items { get; private set; } = new(StringComparer.Ordinal);
    public Sealed? SealedMacros { get; set; }

    public bool HasMacros => SealedMacros != null;

    private PerchBundle() { }

    // ---- making one

    /// <summary>Macros are written only when <paramref name="passphrase"/> is given and not empty; otherwise they are left out entirely.</summary>
    public static PerchBundle Make(IReadOnlyDictionary<string, JsonElement> items, IReadOnlyDictionary<string, MacroBlob>? macros, string? passphrase,
                                   string appVersion, string host, DateTimeOffset date, int iterations = DefaultIterations)
    {
        var bundle = new PerchBundle
        {
            CreatedAt = PerchJson.FloorToSecond(date), AppVersion = appVersion, Host = host,
            Items = PerchJson.CopyItems(items),
        };
        if (!string.IsNullOrEmpty(passphrase) && macros is { Count: > 0 })
        {
            var salt = RandomNumberGenerator.GetBytes(SaltSize);
            var key = Derive(passphrase, salt, iterations);
            var plain = new UTF8Encoding(false).GetBytes(MacrosJson(macros));
            var nonce = RandomNumberGenerator.GetBytes(NonceSize);
            var cipher = new byte[plain.Length];
            var tag = new byte[TagSize];
            using (var gcm = new AesGcm(key, TagSize)) gcm.Encrypt(nonce, plain, cipher, tag, Header(salt));
            var box = new byte[NonceSize + cipher.Length + TagSize];
            nonce.CopyTo(box, 0); cipher.CopyTo(box, NonceSize); tag.CopyTo(box, NonceSize + cipher.Length);
            bundle.SealedMacros = new Sealed { Kdf = KdfName, Iterations = iterations, Salt = salt, Box = box };
        }
        return bundle;
    }

    // ---- opening one

    /// <summary>Check a file before anything is read from it.</summary>
    public static PerchBundle Read(byte[] data)
    {
        if (data.Length > MaximumBytes) throw new BackupException(BackupErrorKind.TooLarge);
        if (!PerchJson.TryParse(data, out var root) || root.ValueKind != JsonValueKind.Object || root.Str("format") != FormatName)
            throw new BackupException(BackupErrorKind.NotABackup);
        if (root.Int("schemaVersion") is { } v && v > CurrentSchema) throw new BackupException(BackupErrorKind.NewerFormat, version: v);
        try
        {
            var b = new PerchBundle
            {
                Format = FormatName,
                SchemaVersion = root.Int("schemaVersion") ?? throw new FormatException("schemaVersion is missing"),
                AppVersion = root.Str("appVersion") ?? throw new FormatException("appVersion is missing"),
                Host = root.Str("host") ?? throw new FormatException("host is missing"),
            };
            if (!PerchJson.TryParseDate(root.Str("createdAt"), out var created)) throw new FormatException("createdAt is missing or not a date");
            b.CreatedAt = created;
            if (root.Prop("items") is not { ValueKind: JsonValueKind.Object } items) throw new FormatException("items is missing");
            foreach (var p in items.EnumerateObject()) b.Items[p.Name] = p.Value.Clone();
            if (root.Prop("sealedMacros") is { ValueKind: JsonValueKind.Object } s)
            {
                b.SealedMacros = new Sealed
                {
                    Kdf = s.Str("kdf") ?? throw new FormatException("the seal has no kdf"),
                    Iterations = s.Int("iterations") ?? throw new FormatException("the seal has no iteration count"),
                    Salt = Convert.FromBase64String(s.Str("salt") ?? throw new FormatException("the seal has no salt")),
                    Box = Convert.FromBase64String(s.Str("box") ?? throw new FormatException("the seal has no box")),
                };
            }
            return b;
        }
        catch (Exception e) when (e is FormatException or InvalidOperationException or JsonException)
        {
            throw new BackupException(BackupErrorKind.Damaged, e.Message);
        }
    }

    /// <summary>The macros, if there are any and the passphrase is right.</summary>
    public Dictionary<string, MacroBlob> Macros(string passphrase)
    {
        var sealedBox = SealedMacros ?? throw new BackupException(BackupErrorKind.NoMacros);
        if (sealedBox.Kdf != KdfName || sealedBox.Iterations < 1 || sealedBox.Iterations > 5_000_000 || sealedBox.Salt.Length < 8)
            throw new BackupException(BackupErrorKind.Damaged, "the macro seal is not one this Perch understands");
        var key = Derive(passphrase, sealedBox.Salt, sealedBox.Iterations);
        var box = sealedBox.Box;
        if (box.Length < NonceSize + TagSize) throw new BackupException(BackupErrorKind.WrongPassphrase);
        var plain = new byte[box.Length - NonceSize - TagSize];
        try
        {
            using var gcm = new AesGcm(key, TagSize);
            gcm.Decrypt(box.AsSpan(0, NonceSize), box.AsSpan(NonceSize, plain.Length), box.AsSpan(box.Length - TagSize, TagSize), plain, Header(sealedBox.Salt));
        }
        catch (CryptographicException) { throw new BackupException(BackupErrorKind.WrongPassphrase); }
        try { return ParseMacros(plain); }
        catch (Exception e) when (e is FormatException or InvalidOperationException or JsonException)
        {
            throw new BackupException(BackupErrorKind.Damaged, e.Message);
        }
    }

    /// <summary>The file's bytes: the same pretty-printed, sorted-key JSON the Mac writes.</summary>
    public byte[] ToBytes() => PerchJson.WriteBytes(ToElement());

    public JsonElement ToElement()
    {
        var o = PerchJson.Obj(
            ("format", FormatName), ("schemaVersion", SchemaVersion), ("createdAt", PerchJson.FormatDate(CreatedAt)),
            ("appVersion", AppVersion), ("host", Host), ("items", PerchJson.ItemsObject(Items)));
        if (SealedMacros is { } s)
            o["sealedMacros"] = PerchJson.Obj(("kdf", s.Kdf), ("iterations", s.Iterations), ("salt", Convert.ToBase64String(s.Salt)), ("box", Convert.ToBase64String(s.Box)));
        return PerchJson.ToElement(o);
    }

    // ---- plumbing

    private static byte[] Header(byte[] salt) => Encoding.UTF8.GetBytes("perch-backup/macros/1").Concat(salt).ToArray();

    private static byte[] Derive(string passphrase, byte[] salt, int iterations) =>
        Rfc2898DeriveBytes.Pbkdf2(Encoding.UTF8.GetBytes(passphrase), salt, iterations, HashAlgorithmName.SHA256, 32);

    private static string MacrosJson(IReadOnlyDictionary<string, MacroBlob> macros)
    {
        var o = new JsonObject();
        foreach (var (id, blob) in macros)
            o[id] = PerchJson.Obj(("count", blob.Count), ("data", Convert.ToBase64String(blob.Data)));
        return PerchJson.Write(o);
    }

    private static Dictionary<string, MacroBlob> ParseMacros(byte[] plain)
    {
        var root = PerchJson.Parse(plain);
        if (root.ValueKind != JsonValueKind.Object) throw new FormatException("the macros are not a list");
        var result = new Dictionary<string, MacroBlob>(StringComparer.Ordinal);
        foreach (var p in root.EnumerateObject())
            result[p.Name] = new MacroBlob(p.Value.Int("count") ?? throw new FormatException("a macro has no count"),
                                           Convert.FromBase64String(p.Value.Str("data") ?? throw new FormatException("a macro has no data")));
        return result;
    }
}
