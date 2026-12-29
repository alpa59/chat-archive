namespace ChatArchive.Core;

/// `To` is exclusive.
public sealed record SearchFilter(long? PhoneId = null, long? ChatId = null, DateTimeOffset? From = null, DateTimeOffset? To = null);

public sealed record ChatHits(ArchivedChat Chat, int Count, ArchivedMessage Latest);

public sealed class SearchQuery
{
    /// Folded, letters and digits only.
    public IReadOnlyList<string> Words { get; }

    SearchQuery(List<string> words) => Words = words;

    /// Null when there is nothing to search for.
    public static SearchQuery? Parse(string text) =>
        TextFolding.Words(TextFolding.Fold(text)) is { Count: > 0 } words ? new SearchQuery(words) : null;

    /// The table to search, called `found`, and the condition on it, with its values from number `first`.
    internal (string Table, string Sql, object[] Values) Condition(int first)
    {
        // Straight from the index's own content table: LIKE on message_text takes over a second in 500,000 messages.
        if (Words.Any(TextFolding.HasNoSpaces))
            return ("message_text_content AS found",
                string.Join(" AND ", Words.Select((_, i) => $"instr(found.c0, ${first + i}) > 0")), [.. Words]);
        return ("message_text AS found", $"found.message_text MATCH ${first}",
            [string.Join(' ', Words.Select(word => $"\"{word}\"")) + "*"]);
    }
}
