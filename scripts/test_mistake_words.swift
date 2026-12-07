import Foundation

@main
struct MistakeWordTests {
    static func main() throws {
        var count = 0
        func check(_ condition: Bool, _ label: String) { precondition(condition, label); count += 1 }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let archive = MistakeArchive(url: folder.appendingPathComponent("marks-v1.json"))
        let prompt = MistakeCue(start: 902.58, end: 904.56, text: "Это выглядит странным.", match: .active)
        let mark = LessonMistake(lessonID: "p:10", videoID: "EJEKg2lkjW4", lessonTitle: "Урок 5.1", playbackTime: 903, cue: prompt)
        let initial = try archive.append(mark)
        check(initial == [mark], "original bookmark")
        let raw = try Data(contentsOf: archive.url)
        let legacy = try JSONSerialization.jsonObject(with: raw) as! [[String: Any]]
        check(legacy[0]["wordDetail"] == nil, "v1 encoding unchanged without detail")
        check(try archive.read() == [mark], "legacy decode")
        let track = try SubtitleTrack(srt: "1\n00:15:02,580 --> 00:15:04,560\nЭто выглядит странным.\n\n2\n00:15:18,100 --> 00:15:19,480\nStrange.\n\n3\n00:15:20,860 --> 00:15:23,120\nIt looks strange.")
        let options = MistakeWordOptions(mark: mark, track: track)
        check(options.suggestedEnglish == nil, "no automatic future answer")
        let en = options.english.first { $0.text == "It looks strange." }!
        check(en.start == 920.86, "separate answer time")
        let detail = MistakeWordDetail(russian: prompt, english: en, selectedIndices: [1])
        check(detail.valid && detail.selectedWords == ["looks"], "select a word")
        check(MistakeWordDetail.words(in: "Don't re-check it; don't.") == ["Don't", "re-check", "it", "don't"], "tokenization")
        check(!MistakeWordDetail(russian: nil, english: en, selectedIndices: []).valid, "empty selection")
        check(!MistakeWordDetail(russian: nil, english: en, selectedIndices: [3]).valid, "out of bounds")
        check(!MistakeWordDetail(russian: nil, english: en, selectedIndices: [1, 1]).valid, "duplicate indices")
        let refined = try archive.refine(id: mark.id, detail: detail)
        check(refined.count == 1 && refined[0].id == mark.id, "no duplicate bookmark")
        check(refined[0].createdAt == mark.createdAt && refined[0].playbackTime == 903 && refined[0].cue == prompt, "first mark retained")
        check(try archive.read() == refined, "persistent word detail")
        let restored = MistakeWordOptions(mark: refined[0], track: nil)
        check(restored.english[restored.suggestedEnglish!].text == en.text, "reopen without SRT")
        func bookmark(_ time: Double, cue: MistakeCue? = nil) -> LessonMistake {
            LessonMistake(lessonID: "test", videoID: nil, lessonTitle: "Test", playbackTime: time, cue: cue)
        }
        check(MistakeWordOptions(mark: bookmark(0), track: nil).english.isEmpty, "missing subtitles")
        // Synthetic regression reproduces the reported 37-second jump, not the actual 5.2 SRT.
        let regression = try SubtitleTrack(srt: "00:18:32,000 --> 00:18:35,000\nMy boss always says it.\n\n00:18:35,000 --> 00:18:38,000\nОн живёт там.\nHe lives there.\n\n00:19:12,000 --> 00:19:14,000\nFeel it.")
        func selected(_ time: Double, _ cue: MistakeCue? = nil) -> MistakeCue? {
            let o = MistakeWordOptions(mark: bookmark(time, cue: cue), track: regression)
            return o.suggestedEnglish.map { o.english[$0] }
        }
        check(selected(1115)?.text == "He lives there.", "18:35 current bilingual cue")
        check(selected(1115)?.start == 1115 && selected(1115)?.end == 1118, "original interval retained")
        check(selected(1114.999)?.text == "My boss always says it.", "previous cue before boundary")
        check(selected(1118) == nil, "half-open end and gap")
        check(selected(1120) == nil, "no arbitrary distant future")
        check(selected(1152)?.text == "Feel it.", "future cue only at its own time")
        let far = MistakeCue(start: 1152, end: 1154, text: "Feel it.", match: .nearest)
        check(selected(1120, far) == nil, "nearest cue start must not replace playback time")
        let explicit = MistakeCue(start: 1152, end: 1154, text: "Feel it.", match: .selected)
        check(selected(1120, explicit)?.text == "Feel it.", "manual cue selection retained")
        let near = MistakeWordOptions(mark: bookmark(1120), track: regression)
        check(near.english[near.nearestIndices(to: 1120)[0]].text == "He lives there.", "manual choices by interval distance")
        let mixed = try SubtitleTrack(srt: "00:00:01,000 --> 00:00:03,000\nОн живёт там — He lives there.\n\n00:00:04,000 --> 00:00:05,000\nThe предложение offer.\n\n00:00:06,000 --> 00:00:08,000\nI know.\nYou know.")
        let mixedOptions = MistakeWordOptions(mark: bookmark(2), track: mixed)
        check(mixedOptions.suggestedEnglish.map { mixedOptions.english[$0].text } == "He lives there.", "inline English run")
        check(MistakeWordOptions(mark: bookmark(4.5), track: mixed).suggestedEnglish == nil, "no invented sentence from isolated words")
        let overlap = try SubtitleTrack(srt: "00:00:01,000 --> 00:00:05,000\nI know.\n\n00:00:02,000 --> 00:00:04,000\nYou know.")
        check(MistakeWordOptions(mark: bookmark(3), track: overlap).suggestedEnglish == nil, "ambiguous overlapping cues")
        let practiceTrack = try SubtitleTrack(srt: "00:18:20,180 --> 00:18:40,540\nHe lives there.")
        func practiceSelection(_ t: Double, _ p: SubtitleTrack? = practiceTrack) -> MistakeCue? {
            let options = MistakeWordOptions(mark: bookmark(t), track: regression, practice: p)
            return options.suggestedEnglish.map { options.english[$0] }
        }
        check(practiceSelection(1115)?.text == "He lives there.", "exercise window at reported time")
        check(practiceSelection(1114)?.start == 1100.18, "exercise overrides spoken cue")
        check(practiceSelection(1120)?.text == "He lives there.", "exercise fills missing speech cue")
        check(practiceSelection(1100.179) == nil, "before exercise window")
        check(practiceSelection(1120.54) == nil, "exercise end excluded")
        check(practiceSelection(1152)?.text == "Feel it.", "outside exercise raw track unchanged")
        check(practiceSelection(1120, nil) == nil, "optional practice absent")
        let ambiguousPractice = try SubtitleTrack(srt: "00:18:20,000 --> 00:18:40,000\nI know.\n\n00:18:30,000 --> 00:18:50,000\nYou know.")
        check(ambiguousPractice.activePracticeCue(at: 1115) == nil, "overlapping practice windows not guessed")
        let mixedPractice = try SubtitleTrack(srt: "00:18:20,000 --> 00:18:40,000\nПример Example.")
        check(mixedPractice.activePracticeCue(at: 1115) == nil, "mixed practice rejected")
        let explicitOptions = MistakeWordOptions(mark: bookmark(1115, cue: explicit), track: regression, practice: practiceTrack)
        check(explicitOptions.suggestedEnglish.map { explicitOptions.english[$0].text } == "Feel it.", "explicit manual choice retained")
        let savedOptions = MistakeWordOptions(mark: refined[0], track: nil, practice: practiceTrack)
        check(savedOptions.suggestedEnglish.map { savedOptions.english[$0].text } == en.text, "saved choice retained")
        let draft = bookmark(1115)
        _ = try archive.append(draft)
        check(try archive.remove(id: draft.id) == refined, "cancel removes only the pending mark")
        check(try archive.read() == refined, "cancel leaves previous records intact")
        do { _ = try archive.refine(id: UUID(), detail: detail); preconditionFailure("missing mark") }
        catch MistakeArchive.ArchiveError.invalid { count += 1 }
        let before = try Data(contentsOf: archive.url)
        do { _ = try archive.refine(id: mark.id, detail: MistakeWordDetail(russian: nil, english: en, selectedIndices: [])); preconditionFailure("invalid detail") }
        catch MistakeArchive.ArchiveError.invalid { count += 1 }
        check(try Data(contentsOf: archive.url) == before, "invalid refinement leaves archive intact")
        let corrupt = Data("invalid archive".utf8)
        try corrupt.write(to: archive.url)
        do { _ = try archive.refine(id: mark.id, detail: detail); preconditionFailure("overwrote corrupt file") }
        catch is DecodingError { count += 1 }
        check(try Data(contentsOf: archive.url) == corrupt, "corrupt file unchanged")
        print("MistakeWordTests: \(count) checks passed")
        for path in CommandLine.arguments.dropFirst() {
            let real = try SubtitleTrack(srt: String(contentsOfFile: path, encoding: .utf8))
            var probes = 0, matched = 0
            for cue in real.cues {
                for time in [cue.start, (cue.start + cue.end) / 2, cue.end] {
                    let o = MistakeWordOptions(mark: bookmark(time), track: real)
                    if let i = o.suggestedEnglish {
                        let item = o.english[i]
                        precondition(item.start <= time && time < item.end, "out-of-interval automatic choice")
                        matched += 1
                    }
                    probes += 1
                }
            }
            print("\(URL(fileURLWithPath: path).lastPathComponent): \(real.cues.count) cues; \(probes) probes; \(matched) in-interval choices; \(probes - matched) no automatic choice")
        }
    }
}
