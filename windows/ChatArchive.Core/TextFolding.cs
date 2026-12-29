using System.Globalization;
using System.Text;

namespace ChatArchive.Core;

/// Search ignores case and accents: "Rødkål" and "rodkal" are the same word.
public static class TextFolding
{
    public static string Fold(string text)
    {
        if (Ascii.IsValid(text)) return text.ToLowerInvariant();
        var folded = new StringBuilder(text.Length);
        foreach (var rune in text.EnumerateRunes())
        {
            // Full-width letters and digits, as in Chinese and Japanese text.
            if (rune.Value is >= 0xFF00 and <= 0xFFEF) folded.Append(rune.ToString().Normalize(NormalizationForm.FormKC));
            else folded.Append(rune);
        }
        var parts = folded.ToString().Normalize(NormalizationForm.FormD);
        folded.Clear();
        foreach (var rune in parts.EnumerateRunes())
        {
            // Accents, and the vowel marks of Hebrew and Arabic. Marks in other scripts are part of the word.
            if (rune.Value is >= 0x0300 and <= 0x036F or >= 0x0591 and <= 0x05C7 or >= 0x064B and <= 0x065F or 0x0670) continue;
            folded.Append(Rune.ToLowerInvariant(rune));
        }
        return folded.Replace("æ", "ae").Replace("ø", "o").ToString().Normalize(NormalizationForm.FormC);
    }

    /// Letters and numbers, with the marks that belong to them.
    internal static List<string> Words(string folded)
    {
        var words = new List<string>();
        var word = new StringBuilder();
        foreach (var rune in folded.EnumerateRunes())
        {
            var isMark = Rune.GetUnicodeCategory(rune) is UnicodeCategory.NonSpacingMark or UnicodeCategory.SpacingCombiningMark;
            if (Rune.IsLetter(rune) || Rune.IsNumber(rune) || (isMark && word.Length > 0)) word.Append(rune);
            else Finish();
        }
        Finish();
        return words;

        void Finish()
        {
            if (word.Length > 0) words.Add(word.ToString());
            word.Clear();
        }
    }

    /// Chinese, Japanese, Korean, Thai, Lao, Khmer and Myanmar, where a word can start anywhere.
    internal static bool HasNoSpaces(string text) => text.EnumerateRunes().Any(r => r.Value is
        >= 0x0E00 and <= 0x0EFF or >= 0x1000 and <= 0x109F or >= 0x1100 and <= 0x11FF or >= 0x1780 and <= 0x17FF
        or >= 0x3040 and <= 0x30FF or >= 0x3130 and <= 0x318F or >= 0x3400 and <= 0x4DBF or >= 0x4E00 and <= 0x9FFF
        or >= 0xAC00 and <= 0xD7AF or >= 0xF900 and <= 0xFAFF or >= 0x20000 and <= 0x3FFFF);
}
