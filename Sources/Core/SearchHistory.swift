import Foundation

/// The searches you opened something from, newest last, to step back through
/// like a shell's history. Stepping back starts from what's in the field and
/// skips a search that's the same as it, then stepping forward past the
/// newest brings that back.
final class SearchHistory {
    static let limit = 100

    private let defaults: UserDefaults?
    private let key: String
    private(set) var searches: [String]
    private var position: Int?
    private var draft = ""

    /// Pass no defaults to keep the history in memory only, as tests do.
    init(defaults: UserDefaults? = .standard, key: String = "searches") {
        self.defaults = defaults
        self.key = key
        searches = defaults?.stringArray(forKey: key) ?? []
    }

    /// Whether a past search is in the field.
    var isBrowsing: Bool { position != nil }

    func record(_ query: String) {
        let query = query.trimmingCharacters(in: .whitespaces)
        position = nil
        guard !query.isEmpty else { return }
        searches.removeAll { $0 == query }
        searches.append(query)
        if searches.count > Self.limit { searches.removeFirst(searches.count - Self.limit) }
        defaults?.set(searches, forKey: key)
    }

    /// The search before the one in the field, or nil if there's none.
    /// `current` is what's in the field, kept if it isn't a past search.
    func older(than current: String) -> String? {
        if position == nil { draft = current }
        var i = (position ?? searches.count) - 1
        while i >= 0, isDraft(searches[i]) { i -= 1 }
        guard i >= 0 else { return nil }
        position = i
        return searches[i]
    }

    /// The search after the one in the field, or what was in the field
    /// before stepping back. Nil if no past search is in the field.
    func newer() -> String? {
        guard var i = position else { return nil }
        i += 1
        while i < searches.count, isDraft(searches[i]) { i += 1 }
        guard i < searches.count else {
            position = nil
            return draft
        }
        position = i
        return searches[i]
    }

    /// For when you type, which makes what's in the field a new search.
    func stopBrowsing() {
        position = nil
    }

    private func isDraft(_ search: String) -> Bool {
        search == draft.trimmingCharacters(in: .whitespaces)
    }
}
