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
        let en = options.english[options.suggestedEnglish!]
        let ru = options.russian[options.suggestedRussian!]
        check(en.text == "It looks strange.", "prefer complete answer")
        check(ru.text == prompt.text, "prompt snapshot")
        check(en.start == 920.86, "separate answer time")
        let detail = MistakeWordDetail(russian: ru, english: en, selectedIndices: [1])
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
        let noCue = LessonMistake(lessonID: "p:11", videoID: nil, lessonTitle: "Other", playbackTime: 0, cue: nil)
        check(MistakeWordOptions(mark: noCue, track: nil).english.isEmpty, "missing subtitles")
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
        if CommandLine.arguments.count > 1 {
            let real = try SubtitleTrack(srt: String(contentsOfFile: CommandLine.arguments[1], encoding: .utf8))
            let actual = MistakeWordOptions(mark: mark, track: real)
            check(actual.russian[actual.suggestedRussian!].text == prompt.text, "real prompt")
            check(actual.english[actual.suggestedEnglish!].text == "It looks strange.", "real answer")
        }
        print("MistakeWordTests: \(count) checks passed")
    }
}
