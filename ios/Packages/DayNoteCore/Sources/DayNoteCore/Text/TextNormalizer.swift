import Foundation

/// Lightweight bilingual (Indonesian / English) text utilities shared by
/// language detection, retrieval, deduplication and extraction.
public enum TextNormalizer {
    public static func normalize(_ text: String) -> String {
        text.folding(options: [.diacriticInsensitive, .caseInsensitive, .widthInsensitive], locale: nil)
            .replacingOccurrences(of: "’", with: "'")
    }

    /// Lower-cased word tokens (letters/digits), keeping in-word apostrophes and hyphens out.
    public static func words(_ text: String) -> [String] {
        let lowered = normalize(text)
        var tokens: [String] = []
        var current = ""
        for scalar in lowered.unicodeScalars {
            if CharacterSet.alphanumerics.contains(scalar) {
                current.unicodeScalars.append(scalar)
            } else if !current.isEmpty {
                tokens.append(current)
                current = ""
            }
        }
        if !current.isEmpty { tokens.append(current) }
        return tokens
    }

    /// Tokens for indexing: stopwords removed and light stemming applied.
    public static func indexTokens(_ text: String) -> [String] {
        words(text).compactMap { w in
            guard w.count > 1, !Stopwords.all.contains(w) else { return nil }
            return Stemmer.stem(w)
        }
    }
}

public enum Stopwords {
    public static let indonesian: Set<String> = [
        "yang", "dan", "di", "ke", "dari", "untuk", "dengan", "ini", "itu", "pada", "adalah", "akan", "atau",
        "juga", "saya", "aku", "kamu", "anda", "kami", "kita", "mereka", "dia", "ia", "tidak", "bukan", "sudah",
        "belum", "ada", "bisa", "dapat", "harus", "perlu", "lagi", "saja", "dalam", "oleh", "sebagai", "tentang",
        "tolong", "mohon", "apa", "apakah", "bagaimana", "kapan", "siapa", "mana", "kenapa", "mengapa", "nya",
        "jadi", "karena", "tapi", "tetapi", "jika", "kalau", "agar", "supaya", "hingga", "sampai", "para", "pun",
        "lah", "kah", "dong", "ya", "sih", "deh", "nih", "buat", "bikin", "mau", "ingin", "sangat", "lebih",
        "semua", "setiap", "masih", "telah", "sedang", "maka", "seperti", "secara", "antara", "hari", "nanti",
    ]

    public static let english: Set<String> = [
        "the", "a", "an", "and", "or", "of", "to", "in", "on", "for", "with", "is", "are", "was", "were", "be",
        "been", "it", "this", "that", "these", "those", "i", "me", "my", "you", "your", "we", "our", "they",
        "he", "she", "his", "her", "them", "not", "do", "does", "did", "have", "has", "had", "will", "would",
        "can", "could", "should", "please", "what", "how", "when", "who", "where", "why", "which", "at", "by",
        "from", "as", "but", "if", "so", "about", "into", "than", "then", "there", "here", "just", "also",
        "need", "want", "all", "any", "some", "more", "very",
    ]

    public static let all: Set<String> = indonesian.union(english)
}

/// Conservative stemmer: Indonesian affix stripping (Nazief–Adriani inspired, simplified)
/// plus basic English suffix stripping. Conservative by design to avoid over-stemming.
public enum Stemmer {
    private static let idSuffixes = ["kannya", "annya", "kan", "an", "nya", "lah", "kah"]
    private static let idPrefixes = ["memper", "menge", "meng", "meny", "mem", "men", "me", "peng", "peny", "pem", "pen", "per", "pe", "ber", "ter", "di", "ke", "se"]
    private static let enSuffixes = ["ations", "ation", "ings", "ing", "ness", "ment", "edly", "ed", "es", "ly", "s"]

    public static func stem(_ word: String) -> String {
        guard word.count > 4, word.allSatisfy({ $0.isLetter }) else { return word }
        var w = word
        for s in enSuffixes where w.hasSuffix(s) && w.count - s.count >= 4 {
            w.removeLast(s.count)
            return w
        }
        for s in idSuffixes where w.hasSuffix(s) && w.count - s.count >= 4 {
            w.removeLast(s.count)
            break
        }
        for p in idPrefixes where w.hasPrefix(p) && w.count - p.count >= 4 {
            w.removeFirst(p.count)
            break
        }
        return w
    }
}

public extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }

    /// Uppercases the first character only.
    var capitalizedFirst: String {
        guard let first else { return self }
        return first.uppercased() + dropFirst()
    }

    /// Approximate LLM token count (≈4 characters per token for Latin scripts).
    var approximateTokenCount: Int { max(1, count / 4) }
}
