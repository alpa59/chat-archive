using System.Globalization;
using System.Text;

namespace ChatArchive.Core;

/// A protobuf message without its description. Reading stops at anything it cannot follow.
public sealed class Protobuf
{
    static readonly UTF8Encoding StrictUtf8 = new(false, throwOnInvalidBytes: true);
    readonly List<(ulong Field, ulong Value)> numbers = [];
    readonly List<(ulong Field, ReadOnlyMemory<byte> Value)> parts = [];

    public Protobuf(ReadOnlyMemory<byte> rest)
    {
        while (Number(ref rest) is { } tag)
        {
            var length = 0ul;
            switch (tag & 7)
            {
                case 0:
                    if (Number(ref rest) is not { } value) return;
                    numbers.Add((tag >> 3, value));
                    break;
                case 1: length = 8; break;
                case 2:
                    if (Number(ref rest) is not { } size) return;
                    length = size;
                    break;
                case 5: length = 4; break;
                default: return;
            }
            if (length > (ulong)rest.Length) return;
            if ((tag & 7) == 2) parts.Add((tag >> 3, rest[..(int)length]));
            rest = rest[(int)length..];
        }
    }

    static ulong? Number(ref ReadOnlyMemory<byte> rest)
    {
        ulong value = 0;
        for (var shift = 0; shift < 64 && rest.Length > 0; shift += 7)
        {
            var part = rest.Span[0];
            rest = rest[1..];
            value |= (ulong)(part & 0x7F) << shift;
            if (part < 0x80) return value;
        }
        return null;
    }

    public IEnumerable<ulong> Numbers(ulong field) => numbers.Where(n => n.Field == field).Select(n => n.Value);
    public IEnumerable<Protobuf> Messages(ulong field) => parts.Where(p => p.Field == field).Select(p => new Protobuf(p.Value));
    public bool Has(ulong field) => parts.Any(p => p.Field == field);

    /// Without empty ones.
    public IEnumerable<string> Texts(ulong field)
    {
        foreach (var part in parts.Where(p => p.Field == field && p.Value.Length > 0))
        {
            string text;
            try { text = StrictUtf8.GetString(part.Value.Span); }
            catch (DecoderFallbackException) { continue; }
            yield return text;
        }
    }
}

/// What WhatsApp packs into single columns. The field numbers are undocumented, see the spec.
public static class WhatsAppFormats
{
    /// From ZMETADATA.
    public static (string? ReplyTo, bool IsForwarded) Link(byte[]? metadata)
    {
        var packed = new Protobuf(metadata);
        return (packed.Texts(5).LastOrDefault(), packed.Numbers(17).LastOrDefault() > 0);
    }

    /// The text and buttons of an automatic message from a company, from ZMETADATA.
    public static string? Template(byte[]? metadata)
    {
        var template = new Protobuf(metadata).Messages(24).Select(m => m.Messages(1).FirstOrDefault()).FirstOrDefault(m => m != null);
        if (template?.Texts(6).FirstOrDefault() is not { } body) return null;
        var buttons = template.Messages(8).SelectMany(b => b.Messages(1).Concat(b.Messages(2)))
            .Select(b => b.Texts(1).FirstOrDefault()).OfType<string>().Select(label => $"[{label}]");
        var links = template.Messages(8).SelectMany(b => b.Messages(2)).Select(b => b.Texts(2).FirstOrDefault()).OfType<string>();
        return string.Join("\n", [body, .. buttons, .. links]);
    }

    /// "❤️ Pedro, 👍 You", oldest first, from ZRECEIPTINFO. A channel has counts and no names.
    public static string? Reactions(Protobuf receipt, Func<string, string> name)
    {
        var found = new List<(ulong Time, string Text)>();
        foreach (var group in receipt.Messages(7))
        {
            foreach (var entry in group.Messages(1))
                if (entry.Texts(3).FirstOrDefault() is { } emoji)
                    found.Add((entry.Numbers(4).FirstOrDefault(), $"{emoji} {(entry.Texts(2).FirstOrDefault() is { } jid ? name(jid) : "Unknown member")}"));
            // Without a JID it is the phone's owner.
            foreach (var entry in group.Messages(2))
                if (entry.Texts(2).FirstOrDefault() is { } emoji) found.Add((entry.Numbers(3).FirstOrDefault(), $"{emoji} You"));
            foreach (var entry in group.Messages(3).SelectMany(g => g.Messages(1)))
                if (entry.Texts(1).FirstOrDefault() is { } emoji && entry.Numbers(2).Any())
                    found.Add((ulong.MaxValue, $"{emoji} {entry.Numbers(2).First()}"));
        }
        return found.Count == 0 ? null : string.Join(", ", found.OrderBy(f => f.Time).Select(f => f.Text));
    }

    /// The question and a line for each option with who chose it, from ZRECEIPTINFO.
    public static string? Poll(Protobuf receipt, Func<string, string> name)
    {
        if (receipt.Messages(8).FirstOrDefault() is not { } poll || poll.Texts(2).FirstOrDefault() is not { } question) return null;
        var votes = poll.Messages(5)
            .Select(v => (Voter: v.Texts(4).FirstOrDefault() is { } jid ? name(jid) : "Unknown member", Options: v.Numbers(1).ToHashSet()))
            .Concat(poll.Messages(6).Select(v => (Voter: "You", Options: v.Numbers(1).ToHashSet()))).ToList();
        var options = poll.Messages(3).Select((option, index) =>
        {
            var voters = string.Join(", ", votes.Where(v => v.Options.Contains((ulong)index)).Select(v => v.Voter));
            return $"• {option.Texts(1).FirstOrDefault()}{(voters == "" ? "" : ": " + voters)}";
        });
        return string.Join("\n", [question, .. options]);
    }

    /// ZPUSHNAME of a message holds base64 and not a name.
    public static bool IsEdited(string? info)
    {
        if (info == null) return false;
        var bytes = new byte[info.Length];
        return Convert.TryFromBase64String(info, bytes, out var count) && new Protobuf(bytes.AsMemory(0, count)).Has(7);
    }

    /// A line for each card with the name, phone numbers and email addresses.
    public static string? Contacts(string? names, string? cards)
    {
        var lines = (cards ?? "").Split("_$!<VCard-Separator>!$_").Select(Contact).OfType<string>().ToList();
        if (lines.Count == 0) lines = [.. (names ?? "").Split("_$!<Name-Separator>!$_", StringSplitOptions.RemoveEmptyEntries)];
        return lines.Count == 0 ? null : string.Join("\n", lines);
    }

    static string? Contact(string card)
    {
        string? name = null;
        var details = new List<string>();
        foreach (var line in card.Replace("\r\n", "\n").Replace("\n ", "").Split('\n'))
        {
            var colon = line.IndexOf(':');
            if (colon < 0) continue;
            // "item1.TEL;type=CELL" is a TEL.
            var property = line[..colon].Split(';')[0].Split('.')[^1].ToUpperInvariant();
            var value = line[(colon + 1)..].Replace("\\", "").Trim();
            if (value == "") continue;
            if (property == "FN") name = value;
            else if (property is "TEL" or "EMAIL") details.Add(value);
        }
        var known = string.Join(", ", details);
        return name == null ? (known == "" ? null : known) : known == "" ? name : $"{name}: {known}";
    }

    /// "Missed voice call" or "Video call, 12:04".
    public static string Call(bool? isVideo, bool isFromMe, long? outcome, double seconds)
    {
        var kind = isVideo switch { true => "Video call", false => "Voice call", null => "Call" };
        if (seconds is >= 1 and < 1e6)
            return $"{kind}, {TimeSpan.FromSeconds(Math.Floor(seconds)) switch
            {
                { TotalHours: >= 1 } t => string.Create(CultureInfo.InvariantCulture, $"{(int)t.TotalHours}:{t.Minutes:00}:{t.Seconds:00}"),
                var t => string.Create(CultureInfo.InvariantCulture, $"{t.Minutes}:{t.Seconds:00}"),
            }}";
        return outcome switch
        {
            1 => isFromMe ? $"{kind}, not answered" : $"Missed {kind.ToLowerInvariant()}",
            4 => $"{kind}, declined",
            _ => kind,
        };
    }
}
