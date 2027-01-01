import Foundation
import NaturalLanguage
import Accelerate

/// Per-book, queue-confined matcher. No network, file writes, corpus co-occurrences
/// or lookups in the dictionary process. Group 13 is reserved for weak evidence.
final class MapSemantics {
    // A topic is narrower than a color. It can support a link even when an
    // uncommon term or a short phrase is absent from the system word vectors.
    private struct Topic {
        let group: Int
        let members: [String]
        let clues: [String]
        init(_ group: Int, _ members: String, _ clues: String) {
            self.group = group
            self.members = members.components(separatedBy: " ")
            self.clues = clues.components(separatedBy: " ")
        }
    }
    private static let topics = [
        Topic(0,"nostalgic pathos malaise melancholy wistful longing despair grief sadness mourn sorrow sorrowful depressed unhappy heartbreak","忧郁 惆怅 悲伤 怀旧 哀伤 伤感 沮丧 悲哀 抑郁 悲痛 绝望"),
        Topic(0,"shudder sob weep weeping wail cry","哭泣 啜泣 呜咽"),
        Topic(0,"euphoria exultant revel joy bliss happiness delight excited optimism cheer exhilaration laugh laughter smile","喜悦 幸福 高兴 愉快 快乐 欣喜 狂喜 兴奋 乐观 笑声 欢笑 大笑"),
        Topic(0,"shudder trauma aversion eerie anxiety fear terror dread uneasy ominous tense angry rage anger worry","惊恐 令人害怕 可怕 恐惧 害怕 愤怒 讨厌 战栗 焦虑 忧虑 烦躁 恼怒 紧张不安"),
        Topic(0,"tenderness intimately affection love compassion empathy kindness gentle warm fond romantic","温柔 温和 关爱 柔情 慈爱 善良 同情 爱情 情感 感情 心情"),
        Topic(0,"wannabe poseur flaunt bratty snotty cocksure arrogant conceited","傲慢 目中无人 装腔作势 装模作样 任性的"),
        Topic(0,"snotty bratty impolite rude insolent","无礼 没礼貌"),
        Topic(0,"composure sedate stoic resilience resilient courageous brave audacious unflinching calm patience","镇定 沉着 克制 坚韧 勇敢 坚强 冷静 性格 情绪 心态"),
        Topic(0,"glamour allure beguiling seductive sensuality cutesy irresistible charming attractive sultry","魅力 迷人 诱人 诱惑 性感 做作 讨好"),
        Topic(1,"genre sub-genre crossover indie shoegaze hip-hop reggae jazz metalcore punk techno blues ambient dubstep rockabilly folktronica synthpop disco electronic folk bluegrass","民谣 摇滚 流派 乐风 曲风 爵士乐 电子乐 舞曲 说唱 唱片"),
        Topic(1,"folk folktronica acoustic folk-rock bluegrass","民俗 民间的 电民谣"),
        Topic(1,"quartet ensemble trio duet orchestra chorus choir solo symphony concerto band musician singer composer","四重 三重 二重 合唱 合奏 乐队 音乐家 歌手 演奏 演唱 作曲"),
        Topic(1,"instrumental synth timbre piano guitar melody chord rhythm tune harmony beat riff violin drum bass dissonance pitch acoustic harmonica harp","旋律 音色 音高 吉他 鼓点 琴弦 乐器 节奏 钢琴 和弦 和声 不和谐音 音符 提琴"),
        Topic(1,"shrill squeaky muffle snarl hush jingle whistle hiss whisper rustle rumble squeal clang chime noisy","声音 嘎吱 叮当 叮咚 低语 尖声 刺耳 声响 噪声 轰鸣 鸣叫"),
        Topic(1,"anthem lullaby chant mantra lyric song ballad singing music","音乐 乐曲 歌曲 歌唱 歌词 歌声 歌谣"),
        Topic(1,"timbre fuzzy recording mid-fi lo-fi hi-fi audio stereo","音质 保真 音频 音响 录音"),
        Topic(1,"synth sample sampling remix plunderphonic plunderphonics","采样 混音"),
        Topic(1,"stardom grammy nomination debut acclaim concert performance showbiz festival","成名 演出 音乐会 首演 首秀 首张专辑"),
        Topic(2,"metaphor trope nuance vernacular phonological dialect connotation idiom language pun speech poetry diction archaic","语言 口语 修辞 发音 词义 隐喻 诗歌 词汇 语法 古体的 习语"),
        Topic(2,"portrayal persona villain character protagonist narrator","人物 主角 描绘 形象"),
        Topic(2,"embodiment archetype paragon symbol","象征 典范 化身 典型"),
        Topic(2,"recount rehash narrative retell","重讲 讲述 叙述"),
        Topic(2,"spinoff trilogy plot novel story literature author writer narrative fiction cinema film script","描写 小说 文学 作者 剧情 情节 故事 剧本 影片 电影"),
        Topic(2,"emphasis emphasize underline underscore blurt lambast boast assert express claim declare proclaim utter","强调 说话 宣称 表达 脱口而出 吹嘘"),
        Topic(3,"conviction prosecution arrest burglary accusation law court crime judge penalty guilty fraud deceive criminal police prison lawyer plaintiff defendant","法律 法院 犯罪 欺骗 行骗 诈骗 判决 起诉 罪行 盗窃 非法 拘捕 警察 律师 原告 被告"),
        Topic(3,"parliament conservatism imperial statecraft autonomy advocacy politics government democracy liberalism election war military diplomacy treaty","国家 政治 统治 政府 政权 民主 议会 政党 战争 军事 外交 条约"),
        Topic(3,"racism disparity dignity egalitarianism fraternity clique normativity society community social family gender culture","社会 文化 群体 种族 家庭 民族 社团 性别 平等 歧视"),
        Topic(3,"abide adhere commitment pledge allegiance loyalty obligation duty","责任 承诺 义务 忠诚 遵守"),
        Topic(4,"analysis scrutinize inquiry delve observe method research study hypothesis experiment investigate explore","科学 研究 分析 审查 调查 观察 实验 假说 认知"),
        Topic(4,"metric gauge indicator measure accuracy data","测量 衡量 指标 数据 统计"),
        Topic(4,"validity validate validated verification evidence proof","验证 证实 有效性 正确性"),
        Topic(4,"competency proficient credentials prowess eligibility qualification competence expert ability skill","合格 资格 熟练 能力 技能 专业知识"),
        Topic(4,"ambiguous nonspecific generic vague unclear elusive uncertainty obscure abstract complex","含糊 模棱两可 难懂 抽象 难以捉摸 不明确"),
        Topic(5,"impede thwart stifle interfere curtail hinder obstruct block hamper restrict prevent constrain","阻碍 阻止 妨碍 干扰 抑制 阻挠 限制 障碍"),
        Topic(5,"incentive impetus catalyst conducive facilitate encourage accelerate promote assist support aid help","催化 促进 鼓励 激励 协助 帮助 推动 援助"),
        Topic(5,"aggravate exacerbate jeopardise worsen deteriorate harm damage threaten","恶化 加剧 加重 危及 损害 破坏"),
        Topic(5,"augment ameliorate restoration replenish improve recover increase expand enhance reduce transform evolve change","改变 变化 改善 增长 提高 增加 发展 恢复 减少 扩大 转变"),
        Topic(5,"aggregate incorporate encompass component integral unified merge combine include contain mixture","组成 包含 整合 合并 构成 包括 集合 结合"),
        Topic(6,"flit glide hurtle meander linger stray move walk run wander float crawl spin turn vanish","移动 滑动 奔跑 跳跃 行走 飘动 转动 运动 消失"),
        Topic(6,"clench pinch snatch wield mash grasp hold swing grip throw pull press hit shake","挥舞 抓住 紧握 挥动 打击 挤压 敲打"),
        Topic(6,"whiff palpable tangible peek sense touch taste inhale smell glance gaze","可触 触摸 气味 触觉 瞥见 味道 吸入 闻到"),
        Topic(7,"glossy lipstick makeup cosmetic","口红 化妆"),
        Topic(7,"tweed collar uniform canvas dress fashion textile clothing silk leather","穿着 衣服 装饰 服装 丝绸 皮革 织物 衣领"),
        Topic(7,"malleable stiff curvy flimsy molding sculpture shape texture flexible solid rough smooth","质地 弯曲 纹理 塑形 模制 坚硬 光滑 柔软 形状"),
        Topic(7,"glossy sleek metallic twinkle glitter shimmer shiny vivid color colourful","闪烁 光泽 颜色 色彩 明亮 闪耀"),
        Topic(7,"blur blurry hazy murky washed-out pale shadow","褪色 阴暗 阴沉 模糊 黝暗 朦胧"),
        Topic(8,"stupor faint coma blackout","昏厥 昏迷"),
        Topic(8,"stupor hypnosis drowsiness sleep","催眠 睡眠"),
        Topic(8,"anemic feeble weakness fatigue exhaustion","体弱 无力 衰弱 贫血"),
        Topic(8,"acute abnormal toxic blister vein health disease medicine illness pain anatomy heart blood brain","身体 器官 疾病 健康 心脏 血液 生理 医学 疼痛 症状 神经 病毒 细胞"),
        Topic(8,"glucose sweet saccharine sugar","含糖 糖精 甜的"),
        Topic(8,"lychee rosemary fruit food spicy bitter","食品 食物 水果 辛辣"),
        Topic(8,"perennial lilac pothos offspring flora plant animal tree flower forest wildlife biology","植物 动物 生物 花卉 树木 生态 森林 哺乳 昆虫"),
        Topic(9,"interval lull pause duration short-lived temporary fleeting transient","暂停 间歇 短暂 短期 持久 暂时"),
        Topic(9,"thereafter ultimately initially punctually amid atop distant spatial merely utterly suddenly only rarely frequency","时间 频率 随后 最终 准时 起初 偶尔 空间 完全地 仅仅 程度"),
        Topic(10,"shipyard shipowner lng ship naval sailor vessel cargo maritime boat harbour yacht pirate ocean shipping","船舶 航运 船只 船厂 水手 造船 海运 海港 航海 油轮 海军 海盗 天然气"),
        Topic(11,"acquisition commodification turnover consumerist consumerism consumer business commerce economy marketing investment profit income wealth trade financial","市场 经济 金融 贸易 商业 消费 货币 资本 支出 收入 投资 购买 利润 销售 商品"),
        Topic(11,"efficient versatile workhorse entrepreneur pioneer freelancer employee employer enterprise professional job company salary","工作 职员 公司 自由职业 雇员 企业 职业 效率 薪水"),
        Topic(12,"metropolitan monument grave sanctuary city building church temple skyline architecture town neighbourhood village house","建筑 地区 城市 场所 寺庙 教堂 乡村 城镇 街道 纪念碑 都市 建筑物")
    ]
    // Only supplement an absent entry when the term itself is unambiguous.
    private static let missing: [String:String] = [
        "mid-fi":"中保真音质", "shoegaze":"盯鞋摇滚", "sub-genre":"子流派",
        "plunderphonic":"以现成录音采样拼贴的", "plunderphonics":"采样拼贴音乐"
    ]
    private static let functionWords: Set<String> = ["a","an","the","and","or","but","of","to","by","from","for","be","have","get","do","make","let","it","this","that","what","will","can","must","would","could","should"]

    private let embedding: NLEmbedding?
    private var vectors = [String:[Float]]()
    private var absent = Set<String>()
    private var tags = [String:[Int]]()
    private let examples: [String:Int]
    // A short reading gloss belongs to the preview only. Do not replace stored
    // definitions or infer an edge from two words occurring in the same passage.
    static func readingGloss(_ entry: BookWord, group: Int, fallback: String) -> String {
        func has(_ fragment: String) -> Bool {
            entry.contexts?.contains { $0.text.localizedCaseInsensitiveContains(fragment) } == true
        }
        switch entry.lemma.lowercased() {
        case "folk" where group == 1 && (has("shoegaze") || has("folk music") || has("folk rock")): return "民谣"
        case "indie" where group == 1 && has("indie rock"): return "独立音乐的"
        case "folktronica": return "电子民谣"
        case "ensemble" where group == 1: return "合奏团"
        case "trio" where group == 1: return "三人组合"
        case "freelancer": return "自由职业者"
        case "ambience": return "氛围"
        case "crunchy" where has("songs"): return "音色粗粝有力的"
        case "saccharine" where has("jingles"): return "甜腻的"
        case "lull" where has("into a trance"): return "使人渐入恍惚状态"
        case "kiss-off" where has("sending a kiss-off"): return "不客气地回绝"
        case "faint" where has("faint and murky"): return "隐约的"
        case "nauseam" where has("ad nauseam"): return "ad nauseam · 反复到令人厌烦"
        default: return fallback
        }
    }
    private static let prefix = try! NSRegularExpression(pattern: #"^\s*(?:(?:\[[^\]]*\]|【[^】]*】|[a-zA-Z]+\.)\s*)+"#)

    init() {
        embedding = NLEmbedding.wordEmbedding(for: .english)
        // The built-in vocabulary describes topics, never a reader’s saved list.
        var vocabulary = [String:Int]()
        for topic in Self.topics {
            for member in topic.members { vocabulary[member] = topic.group }
        }
        examples = vocabulary
        for (i, topic) in Self.topics.enumerated() {
            for name in topic.members { tags[name, default:[]].append(i) }
        }
    }

    private func vector(_ key: String) -> [Float]? {
        if let cached = vectors[key] { return cached }
        guard let embedding, !absent.contains(key) else { return nil }
        guard let raw = embedding.vector(for:key) else { absent.insert(key); return nil }
        let norm = sqrt(vDSP.sumOfSquares(raw))
        guard norm > 0 else { return nil }
        let result = raw.map { Float($0 / norm) }
        vectors[key] = result
        return result
    }

    private func definition(_ value: String) -> String {
        let input = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return Self.prefix.stringByReplacingMatches(in: input, range: NSRange(input.startIndex..., in: input), withTemplate: "")
    }

    func match(_ word: BookWord, among membership: [String:Int]) -> (group: Int, links: [String], gloss: String) {
        let key = word.lemma.lowercased()
        let text = definition(String((word.translation ?? "").prefix(256)))
        let senses = text.split(whereSeparator: { ",;，；、\n".contains($0) }).map { definition(String($0)) }
        let first = senses.first ?? ""
        let gloss = first.isEmpty ? Self.missing[key] ?? "暂缺释义" : String(first.prefix(24))
        guard !Self.functionWords.contains(key) else { return (13, [], gloss) }
        let v = vector(key)
        let topics = Self.topics
        let sense = Self.readingGloss(word, group:13, fallback:"")
        let topicKey: String
        switch (key,sense) {
        case ("faint","隐约的"): topicKey = "hazy"
        case ("saccharine","甜腻的"): topicKey = "cutesy"
        case ("lull","使人渐入恍惚状态"): topicKey = "sedate"
        default: topicKey = key
        }
        let exact = tags[topicKey] ?? (key.hasSuffix("ly") ? tags[String(key.dropLast(2))] : nil) ?? []
        var clues = [Int:Float]()
        for (i, topic) in topics.enumerated() where !text.isEmpty {
            for clue in topic.clues where text.contains(clue) {
                clues[i] = max(clues[i] ?? 0, first.contains(clue) ? 0.96 : 0.74)
            }
        }
        for i in exact { clues[i] = 1.25 }
        // Each family gets at most three votes. Large groups cannot drown
        // out smaller ones simply because they have more members.
        var candidates = [(name:String, score:Float)]()
        var votes = [[Float]](repeating: [], count:13)
        if let v {
            for (name, g) in examples where g >= 0 && g < 13 && name != key {
                guard let other = vector(name) else { continue }
                let sim = vDSP.dot(v,other)
                if sim > 0.31 { votes[g].append(sim) }
            }
        }
        var best:Float = 0.505, group = 13
        for g in votes.indices {
            let top = votes[g].sorted(by: >).prefix(3)
            let evidence = clues.compactMap { topics[$0.key].group == g ? $0.value : nil }.max() ?? 0
            if g == 9 && evidence == 0 { continue }
            let score = (top.first ?? 0) + top.dropFirst().reduce(0, +) * 0.16 + evidence
            if score > best { best = score; group = g }
        }
        guard group != 13 else { return (13,[],gloss) }
        let matchesExact = exact.contains { topics[$0].group == group }
        let active = clues.filter { topics[$0.key].group == group && (!matchesExact || exact.contains($0.key)) }
        // A group match alone is not enough to draw an edge. Require either
        // high vector similarity or evidence inside the same narrower topic.
        var bridge: (name: String, score: Float)?
        for (name, g) in membership where g != 13 && name != word.lemma {
            let norm = name.lowercased()
            let sim: Float = v.flatMap { a in vector(norm).map { vDSP.dot(a,$0) } } ?? 0
            if g != group {
                // Keep only the closest strong bridge. Time and degree words
                // often modify unrelated topics, so don't link across them.
                if g != 9, group != 9, sim >= 0.55, (sim > (bridge?.score ?? 0) ||
                    (sim == bridge?.score && name < (bridge?.name ?? ""))) {
                    bridge = (name, sim)
                }
                continue
            }
            let common = (tags[norm] ?? []).filter { active[$0] != nil }
            let strength = common.compactMap { active[$0] }.max() ?? 0
            let anchor = common.contains { topics[$0].members.first == norm }
            let missing = v == nil || absent.contains(norm)
            let closeTopic = common.contains { topics[$0].members.count < 9 }
            let supportsAnchor = anchor && (closeTopic || [0,1,4,5,7,8].contains(group))
            let hasTopicalSupport = strength > 0 && (sim >= 0.385 ||
                (supportsAnchor && (missing || sim >= 0.26)) ||
                (closeTopic && sim >= 0.30))
            if sim >= 0.495 || hasTopicalSupport {
                let weight: Float = sim + strength*0.32 + (anchor ? 0.09 : 0)
                candidates.append((name, weight))
            }
        }
        candidates.sort { $0.score != $1.score ? $0.score > $1.score : $0.name < $1.name }

        // For entries like "hinder" a rare adjectival sense can be listed
        // before the common verb. Use the sense supported by the selected topic.
        var brief = gloss
        if !active.isEmpty && !first.isEmpty {
            if let match = senses.first(where: { sense in active.keys.contains { i in
                topics[i].clues.contains(where: { sense.contains($0) })
            }}) { brief = String(match.prefix(24)) }
        }
        var links = candidates.prefix(2).map(\.name)
        if let bridge { links.append(bridge.name) }
        return (group, links, brief)
    }
}
