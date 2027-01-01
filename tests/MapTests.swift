// Run from the lookup source root. Test data is synthetic and never written to the user's book.
// swiftc -O book/BookData.swift book/Map{Layout,Semantics}.swift tests/MapTests.swift -o .build/MapTests
import Foundation

@main
struct MapTests {
    static func main() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let cache = dir.appendingPathComponent("coords.json")
        defer { try? FileManager.default.removeItem(at: dir) }
        let layout = MapLayout(cacheURL:cache)
        let base = ["tenderness","pathos","nostalgic","shudder","timbre","quartet","glossy","impede","thwart"]
        func make(_ words:[String], context:String?=nil) -> BookIndex {
            BookIndex(words:words.map { lemma in
                let refs = context.map { [WordContext(occurrences:[Occurrence(parts:[1],note:nil)],text:$0,
                                                 forms:[lemma],first_seen:nil,last_seen:nil)] }
                return BookWord(lemma:lemma,phonetic:nil,translation:lemma == "melancholy" ? "n. 忧郁" : nil,
                                forms:nil,contexts:refs,example:nil,first_seen:nil,last_seen:nil)
            })
        }
        func points(_ s:MapSnapshot) -> [String:[Double]] {
            Dictionary(uniqueKeysWithValues:s.nodes.map { ($0.word,[$0.x,$0.y]) })
        }
        func validate(_ s:MapSnapshot) {
            precondition(s.nodes.allSatisfy { !$0.gloss.isEmpty && (0..<14).contains($0.group) })
            precondition(s.links.allSatisfy { $0.count==2 && $0[0] != $0[1] && $0.allSatisfy(s.nodes.indices.contains) })
            precondition(Set(s.links.map { $0.sorted() }).count == s.links.count)
        }
        precondition(layout.build(make([])).nodes.isEmpty)
        let single = layout.build(make(["music", "music"]))
        precondition(single.nodes.map(\.word) == ["music"] && single.links.isEmpty)
        precondition(layout.build(make([])).nodes.isEmpty)
        let a = layout.build(make(base)), delta = base + ["melancholy","trio","hinder","zxqflmmty"]
        let b = layout.build(make(delta))
        validate(b)
        let sample = MapLayout(cacheURL: nil).build(make(["trio","quartet","choir","duet"]))
        precondition(!sample.links.isEmpty)
        precondition(Set(b.nodes.map(\.word)) == Set(delta))
        precondition(points(a).allSatisfy { points(b)[$0.key] == $0.value })
        precondition(b.nodes.first { $0.word == "melancholy" }?.group == 0)
        precondition(b.nodes.first { $0.word == "trio" }?.group == 1)
        precondition(b.nodes.first { $0.word == "hinder" }?.group == 5)
        precondition(b.nodes.first { $0.word == "zxqflmmty" }?.group == 13)
        let repeatLookups = layout.build(make(delta,context:"A shared sentence."))
        precondition(repeatLookups.links == b.links && points(repeatLookups) == points(b))
        precondition(repeatLookups.nodes.allSatisfy { $0.contexts == ["A shared sentence."] && $0.parts == [[1]] })
        let reduced = layout.build(make(delta.filter { $0 != "timbre" && $0 != "melancholy" }))
        validate(reduced)
        precondition(reduced.nodes.count == b.nodes.count-2)
        let undo = layout.build(make(delta))
        precondition(points(undo) == points(b) && undo.links == b.links)
        let restart = MapLayout(cacheURL:cache)
        precondition(points(restart.build(make(delta))) == points(b))
        let saved = try String(contentsOf:cache,encoding:.utf8)
        precondition(!saved.contains("A shared sentence.") && !saved.contains("melancholy"))
        print("Map tests passed")
    }
}
