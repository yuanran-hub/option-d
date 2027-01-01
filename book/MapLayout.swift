import Foundation
import CryptoKit

// All work here runs on the reader's private serial queue, never in the lookup process.
// Only the current BookIndex contributes nodes. Start with an empty, private graph.
struct MapNode: Encodable {
    let word: String
    let gloss: String
    let group: Int
    let x, y, radius: Double
    let phonetic, definition: String
    let contexts: [String]
    let parts: [[Int]]
    let forms: [[String]]
    let example: String
}
struct MapSnapshot: Encodable {
    var nodes: [MapNode] = []
    var links: [[Int]] = []
}

final class MapLayout {
    // Anonymous centers keep related groups in familiar places, even across launches.
    private static let centers: [(Double, Double)] = [
        (350,280), (145,115), (470,105), (805,145), (595,315), (745,530),
        (330,530), (110,340), (120,565), (510,590), (915,310), (895,455),
        (640,90), (465,400)
    ]
    private struct Spot: Codable, Equatable {
        let x, y: Double
        let group: Int
    }
    private struct Match {
        let definition: String
        let group: Int
        let links: [String]
        let gloss: String
    }
    private let cacheURL: URL?
    private var spots: [String:Spot] = [:]
    private var lastSaved: [String:Spot] = [:]
    private var matches: [String:Match] = [:]
    private var order: [String] = []
    private lazy var semantics = MapSemantics()

    init(cacheURL: URL?) {
        self.cacheURL = cacheURL
        if let url = cacheURL, let data = try? Data(contentsOf: url),
           let saved = try? JSONDecoder().decode([String:Spot].self, from: data) {
            spots = saved
            lastSaved = saved
        }
    }

    // The cache is disposable. It contains coordinates, not the library or its sentences.
    private func persist(_ active: [String:Spot]) {
        guard let url = cacheURL, active != lastSaved else { return }
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(active).write(to: url, options: .atomic)
            lastSaved = active
        } catch { /* A read-only cache must never prevent the map from opening. */ }
    }

    func build(_ index: BookIndex) -> MapSnapshot {
        var result = MapSnapshot()
        var membership: [String:Int] = [:], indices: [String:Int] = [:]
        var active: [String:Spot] = [:]
        func add(_ w: BookWord, _ gloss: String, _ spot: Spot, _ radius: Double) {
            let lemma = w.lemma
            indices[lemma] = result.nodes.count
            membership[lemma] = spot.group
            let short = MapSemantics.readingGloss(w, group:spot.group, fallback:gloss)
            result.nodes.append(MapNode(word: lemma, gloss: short.isEmpty ? "暂缺释义" : short,
                group: spot.group, x: spot.x, y: spot.y, radius: radius, phonetic: w.phonetic ?? "",
                definition: w.translation ?? "", contexts: (w.contexts ?? []).map(\.text),
                parts: (w.contexts ?? []).map { ($0.occurrences ?? []).flatMap(\.parts) },
                forms: (w.contexts ?? []).map { $0.forms ?? [] },
                example: w.example?.text ?? ""))
        }
        // Keep old positions when several requests share the same timestamp.
        let words = index.words.sorted { ($0.first_seen ?? "") < ($1.first_seen ?? "") }
        var samePrefix = true
        for word in words {
            let name = word.lemma
            guard indices[name] == nil else { continue }
            let i = result.nodes.count
            let definition = (word.translation ?? "") + "\n" + MapSemantics.readingGloss(word,group:13,fallback:"")
            let match: Match
            if samePrefix, i < order.count, order[i] == name,
               let prior = matches[name], prior.definition == definition {
                match = prior
            } else {
                samePrefix = false
                let m = semantics.match(word, among: membership)
                match = Match(definition: definition,group:m.group,links:m.links,gloss:m.gloss)
                matches[name] = match
            }
            let key = Data(SHA256.hash(data:Data(name.utf8)).prefix(16)).base64EncodedString()
            let loc: Spot
            if let p = spots[key], p.group == match.group, (10...990).contains(p.x), (10...675).contains(p.y),
               !result.nodes.contains(where: { hypot(p.x-$0.x,p.y-$0.y) < 14 }) {
                loc = p
            } else {
                let adjacent = match.links.compactMap { indices[$0] }.map { result.nodes[$0] }
                loc = place(group:match.group, adjacent:adjacent, nodes:result.nodes,
                            angle:Double(key.utf8.reduce(0) { $0 + Int($1) }) * 0.73)
                spots[key] = loc
            }
            active[key] = loc
            var seen = Set<Int>()
            for link in match.links {
                guard let other = indices[link], seen.insert(other).inserted else { continue }
                result.links.append([other,i])
            }
            add(word,match.gloss,loc,seen.count > 1 ? 6.4 : 5.65)
        }
        order = result.nodes.map(\.word)
        persist(active)
        matches = matches.filter { indices[$0.key] != nil }
        if spots.count > active.count + 32 { spots = active }
        return result
    }

    // Fit new words beside close neighbours. Never run global repulsion on the existing map.
    private func place(group: Int, adjacent: [MapNode], nodes: [MapNode], angle: Double) -> Spot {
        let (cx,cy) = Self.centers[group]
        let peers = adjacent.filter { $0.group == group }
        var ax = cx, ay = cy
        if let neighbor = peers.first {
            ax = (neighbor.x * 2 + peers.reduce(0) { $0 + $1.x }) / Double(peers.count+2)
            ay = (neighbor.y * 2 + peers.reduce(0) { $0 + $1.y }) / Double(peers.count+2)
        } else if group == 13 {
            // Weak evidence: distribute unconnected words in the spaces between clusters.
            ax = 500 + 390 * cos(angle)
            ay = 350 + 265 * sin(angle * 1.61)
        }
        let origin = Spot(x: ax,y: ay,group: group)
        var best = origin, bestCost = Double.infinity
        for k in 1...3200 {
            let r = 6.8 * sqrt(Double(k)), t = angle + Double(k) * 2.3999632297
            if r > bestCost { break }
            let x = ax + r*cos(t), y = ay + r*sin(t)
            guard (19...981).contains(x), (21...662).contains(y) else { continue }
            var separation = 52.0, penalty = 0.0
            for n in nodes {
                let dx = x-n.x, dy = y-n.y
                if abs(dx) > 52 || abs(dy) > 52 { continue }
                let d = sqrt(dx*dx + dy*dy)
                separation = min(separation,d)
                if d < 21 { break }
                if n.group != group && group != 13 { penalty += max(0,40-d) }
            }
            if separation < 21 { continue }
            let cost = r + penalty + max(0,27-separation)*1.4 + (group == 13 ? 0 : hypot(x-cx,y-cy)*0.15)
            if cost < bestCost { bestCost = cost; best = Spot(x:x,y:y,group:group) }
        }
        if bestCost.isFinite { return best }
        // Very crowded libraries: prefer a free location further away to a hidden word.
        var space = 0.0
        for y in stride(from: 20.0, through: 665, by: 16) {
            for x in stride(from: 20.0, through: 980, by: 16) {
                var gap = Double.infinity
                for n in nodes {
                    gap = min(gap,hypot(n.x-x,n.y-y))
                    if gap <= space { break }
                }
                if gap > space { space = gap; best = Spot(x:x,y:y,group:group) }
            }
        }
        return best
    }
}
