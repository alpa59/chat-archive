using System.Buffers.Binary;
using System.Security.Cryptography;
using System.Text;
using Claunia.PropertyList;

namespace ChatArchive.Core;

/// Opens an encrypted backup with its password. The format is undocumented, see the spec.
public sealed class BackupKeys
{
    readonly Dictionary<uint, byte[]> classKeys;
    readonly byte[] manifestKey;

    /// Apple makes this slow on purpose: expect a few seconds.
    public BackupKeys(string backup, string password)
    {
        if (BackupLocator.Plist(backup, "Manifest.plist") is not { } plist
            || !plist.TryGetValue("BackupKeyBag", out var bag) || bag is not NSData bagData
            || !plist.TryGetValue("ManifestKey", out var key) || key is not NSData keyData) throw ImportException.Damaged;
        classKeys = Unlock(bagData.Bytes, password);
        manifestKey = UnwrapWithClass(keyData.Bytes);
    }

    public void DecryptManifest(string source, string destination)
    {
        using var output = File.Create(destination);
        Decrypt(source, manifestKey, output, PaddingMode.None);
    }

    /// From the `file` column of Manifest.db. Null for an empty file, which is not encrypted.
    public byte[]? FileKey(byte[] record)
    {
        byte[]? wrapped;
        try
        {
            // Apple's archive: a list of objects that point at each other by number.
            var archive = (NSDictionary)PropertyListParser.Parse(record);
            var objects = (NSArray)archive["$objects"];
            NSObject Follow(NSObject value) => value is UID id ? objects[(int)id.ToUInt64()] : value;
            var file = (NSDictionary)Follow(((NSDictionary)archive["$top"])["root"]);
            if (!file.TryGetValue("EncryptionKey", out var pointer)) return null;
            wrapped = Follow(pointer) switch
            {
                NSData data => data.Bytes,
                NSDictionary data => ((NSData)Follow(data["NS.data"])).Bytes,
                _ => null, // "$null"
            };
        }
        catch (Exception) { throw ImportException.Damaged; } // The parser has no common error type.
        return wrapped == null ? null : UnwrapWithClass(wrapped);
    }

    // Keys

    static Dictionary<uint, byte[]> Unlock(byte[] bag, string password)
    {
        var header = new Dictionary<string, byte[]>();
        var classes = new List<Dictionary<string, byte[]>>();
        for (var at = 0; at + 8 <= bag.Length;)
        {
            var tag = Encoding.ASCII.GetString(bag, at, 4);
            var length = (int)Math.Min(Number(bag.AsSpan(at + 4, 4)), (uint)(bag.Length - at - 8));
            var value = bag.AsSpan(at + 8, length).ToArray();
            at += 8 + length;
            // The first UUID is the bag's own, each one after it starts a class.
            if (tag == "UUID" && header.ContainsKey("UUID")) classes.Add([]);
            else if (classes.Count == 0) header[tag] = value;
            else classes[^1][tag] = value;
        }
        if (!header.TryGetValue("DPSL", out var firstSalt) || !header.TryGetValue("DPIC", out var firstRounds)
            || !header.TryGetValue("SALT", out var salt) || !header.TryGetValue("ITER", out var rounds)
            || Number(firstRounds) is 0 or > int.MaxValue || Number(rounds) is 0 or > int.MaxValue) throw ImportException.Damaged;
        var first = Rfc2898DeriveBytes.Pbkdf2(
            Encoding.UTF8.GetBytes(password), firstSalt, (int)Number(firstRounds), HashAlgorithmName.SHA256, 32);
        var passwordKey = Rfc2898DeriveBytes.Pbkdf2(first, salt, (int)Number(rounds), HashAlgorithmName.SHA1, 32);

        var keys = new Dictionary<uint, byte[]>();
        foreach (var item in classes)
        {
            if (!item.TryGetValue("CLAS", out var id) || !item.TryGetValue("WPKY", out var wrapped)
                || !item.TryGetValue("WRAP", out var wrap) || (Number(wrap) & 2) == 0) continue;
            // Unwrapping checks itself, so a failure here means the password.
            keys[Number(id)] = Unwrap(wrapped, passwordKey) ?? throw new ImportException(ImportErrorKind.WrongPassword);
        }
        return keys;
    }

    /// Four bytes with the class, then the key wrapped with that class's key.
    byte[] UnwrapWithClass(byte[] key)
    {
        if (key.Length > 4 && classKeys.TryGetValue(BinaryPrimitives.ReadUInt32LittleEndian(key), out var classKey)
            && Unwrap(key[4..], classKey) is { } unwrapped) return unwrapped;
        throw ImportException.Damaged;
    }

    /// RFC 3394. Null when the key does not fit.
    internal static byte[]? Unwrap(byte[] wrapped, byte[] with)
    {
        if (wrapped.Length < 24 || wrapped.Length % 8 != 0) return null;
        using var aes = Aes.Create();
        aes.Key = with;
        var block = new byte[16]; // The check value, then the piece in work.
        wrapped.AsSpan(0, 8).CopyTo(block);
        var key = wrapped[8..];
        var pieces = key.Length / 8;
        for (var step = 6 * pieces; step > 0; step--)
        {
            var piece = key.AsSpan((step - 1) % pieces * 8, 8);
            var check = BinaryPrimitives.ReadUInt64BigEndian(block) ^ (ulong)step;
            BinaryPrimitives.WriteUInt64BigEndian(block, check);
            piece.CopyTo(block.AsSpan(8));
            aes.DecryptEcb(block, block, PaddingMode.None);
            block.AsSpan(8).CopyTo(piece);
        }
        return BinaryPrimitives.ReadUInt64BigEndian(block) == 0xA6A6A6A6A6A6A6A6 ? key : null;
    }

    static uint Number(ReadOnlySpan<byte> bytes)
    {
        uint number = 0;
        foreach (var b in bytes) number = number << 8 | b;
        return number;
    }

    // Files

    /// In pieces, because a chat database can be larger than the memory.
    internal static void Decrypt(string source, byte[] key, Stream output, PaddingMode padding = PaddingMode.PKCS7)
    {
        using var aes = Aes.Create();
        aes.Key = key;
        aes.IV = new byte[16];
        aes.Padding = padding;
        using var input = File.OpenRead(source);
        try
        {
            using var decryptor = aes.CreateDecryptor();
            using var stream = new CryptoStream(input, decryptor, CryptoStreamMode.Read);
            stream.CopyTo(output, 1 << 20);
        }
        catch (CryptographicException) { throw ImportException.Damaged; }
    }
}
