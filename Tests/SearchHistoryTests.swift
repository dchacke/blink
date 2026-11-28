import Testing

@Suite struct SearchHistoryTests {
    let history = SearchHistory(defaults: nil)

    init() {
        for search in ["safari", "notes", "report"] { history.record(search) }
    }

    @Test func stepsBackAndForward() {
        #expect(history.older(than: "") == "report")
        #expect(history.older(than: "report") == "notes")
        #expect(history.older(than: "notes") == "safari")
        #expect(history.older(than: "safari") == nil)
        #expect(history.newer() == "notes")
        #expect(history.newer() == "report")
        #expect(history.newer() == "")
        #expect(!history.isBrowsing)
        #expect(history.newer() == nil)
    }

    @Test func bringsBackWhatWasTyped() {
        #expect(history.older(than: "cal") == "report")
        #expect(history.newer() == "cal")
    }

    @Test func skipsTheSearchAlreadyInTheField() {
        #expect(history.older(than: "report") == "notes")
        #expect(history.older(than: "notes") == "safari")
        #expect(history.newer() == "notes")
        #expect(history.newer() == "report")
    }

    @Test func movesARepeatedSearchToTheEnd() {
        history.record(" safari ")
        history.record("")
        #expect(history.searches == ["notes", "report", "safari"])
    }

    @Test func keepsTheNewest() {
        for i in 0..<SearchHistory.limit { history.record("\(i)") }
        #expect(history.searches.count == SearchHistory.limit)
        #expect(history.searches.first == "0")
        #expect(history.searches.last == "\(SearchHistory.limit - 1)")
    }

    @Test func typingStopsBrowsing() {
        _ = history.older(than: "")
        history.stopBrowsing()
        #expect(history.older(than: "re") == "report")
    }
}
