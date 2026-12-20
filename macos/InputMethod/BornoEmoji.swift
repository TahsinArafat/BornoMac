import Foundation

/// Borno-authored exact Bengali keywords. No external word list, images, or
/// predictive data. A match only offers a single system-rendered emoji as
/// an explicit alternative. Prefixes and Latin drafts do not match.
enum BornoEmoji {
    private static let entries: [(glyph: String, title: String, words: [String])] = [
        ("😊", "হাসি", ["হাসি", "মুচকি", "মুচকিহাসি"]),
        ("😂", "অট্টহাসি", ["অট্টহাসি", "হাসাহাসি"]),
        ("😄", "আনন্দ", ["আনন্দ", "খুশি", "আনন্দিত"]),
        ("😢", "কান্না", ["কান্না", "কাঁদছি", "কাঁদছে"]),
        ("😔", "মন খারাপ", ["দুঃখ", "বিষণ্ণ", "মনখারাপ"]),
        ("😠", "রাগ", ["রাগ", "রাগান্বিত"]),
        ("😨", "ভয়", ["ভয়", "আতঙ্ক"]),
        ("😴", "ঘুম", ["ঘুম", "ঘুমাচ্ছি", "ঘুমন্ত"]),
        ("❤️", "ভালোবাসা", ["হৃদয়", "ভালোবাসা", "ভালবাসা"]),
        ("🇧🇩", "বাংলাদেশ", ["বাংলাদেশ", "বাঙলাদেশ"]),
        ("👏", "হাততালি", ["তালি", "হাততালি", "করতালি"]),
        ("🎉", "উদ্‌যাপন", ["উদযাপন", "উদ্‌যাপন", "অভিনন্দন"]),
        ("🎂", "জন্মদিন", ["জন্মদিন", "বার্থডে"]),
        ("🎁", "উপহার", ["উপহার", "গিফট"]),
        ("🌸", "ফুল", ["ফুল", "পুষ্প"]),
        ("🌹", "গোলাপ", ["গোলাপ", "গোলাপফুল"]),
        ("🌧️", "বৃষ্টি", ["বৃষ্টি", "বৃষ্টিপাত"]),
        ("☀️", "সূর্য", ["সূর্য", "রোদ"]),
        ("🌙", "চাঁদ", ["চাঁদ", "চন্দ্র"]),
        ("⭐", "তারকা", ["তারকা", "নক্ষত্র"]),
        ("🔥", "আগুন", ["আগুন", "অগ্নি"]),
        ("🐱", "বিড়াল", ["বিড়াল", "বেড়াল"]),
        ("🐶", "কুকুর", ["কুকুর"]),
        ("🐟", "মাছ", ["মাছ", "মৎস্য"]),
        ("🦋", "প্রজাপতি", ["প্রজাপতি"]),
        ("☕", "কফি", ["কফি"]),
        ("🍵", "চা", ["চা"]),
        ("🍚", "ভাত", ["ভাত"]),
        ("🥭", "আম", ["আম"]),
        ("📚", "বই", ["বই", "বইপত্র"]),
        ("⚽", "ফুটবল", ["ফুটবল"]),
        ("🏏", "ক্রিকেট", ["ক্রিকেট"]),
        ("🎵", "গান", ["গান", "সঙ্গীত", "সংগীত"]),
        ("🎮", "ভিডিও গেম", ["ভিডিওগেম"]),
        ("✈️", "বিমান", ["বিমান", "উড়োজাহাজ"]),
    ]

    private static let byWord: [String: BornoCandidateRow] = {
        var result: [String: BornoCandidateRow] = [:]
        for (glyph, title, aliases) in entries {
            let row = BornoCandidateRow(text: glyph, kind: .emoji(title))
            for word in aliases {
                result[word.precomposedStringWithCanonicalMapping] = row
            }
        }
        return result
    }()

    /// Called by the candidate preview/ranking timer only, not by the key
    /// handler. Small bounded lookup with no disk, network, or user history.
    static func suggestion(for literal: String) -> BornoCandidateRow? {
        guard literal.utf8.count <= 72 else { return nil }
        return byWord[literal.precomposedStringWithCanonicalMapping]
    }
}
