import Foundation

struct MistakeCue: Codable, Equatable {
    enum Match: String, Codable { case active, nearest, selected }
    let start: Double
    let end: Double
    let text: String
    let match: Match

    var valid: Bool {
        start.isFinite && end.isFinite && start >= 0 && end > start &&
        !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

struct LessonMistake: Codable, Identifiable, Equatable {
    var id = UUID()
    var createdAt = Date()
    let lessonID: String
    let videoID: String?
    let lessonTitle: String
    let playbackTime: Double
    let cue: MistakeCue?
    var wordDetail: MistakeWordDetail? = nil

    var valid: Bool {
        !lessonID.isEmpty && playbackTime.isFinite && playbackTime >= 0 &&
        createdAt.timeIntervalSinceReferenceDate.isFinite && (cue?.valid ?? true) &&
        (wordDetail?.valid ?? true)
    }
}

// Keep this archive separate from playback progress and bundled subtitles.
struct MistakeArchive {
    let url: URL

    enum ArchiveError: LocalizedError {
        case invalid
        var errorDescription: String? { "Некорректные данные сохранённых ошибок." }
    }

    static func local() -> MistakeArchive {
        let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Mistakes", isDirectory: true)
        return MistakeArchive(url: folder.appendingPathComponent("marks-v1.json"))
    }

    private func validate(_ marks: [LessonMistake]) throws {
        guard marks.allSatisfy({ $0.valid }), Set(marks.map(\.id)).count == marks.count else {
            throw ArchiveError.invalid
        }
    }

    func read() throws -> [LessonMistake] {
        let data: Data
        do { data = try Data(contentsOf: url) }
        catch let error as CocoaError where error.code == .fileReadNoSuchFile { return [] }
        let marks = try JSONDecoder().decode([LessonMistake].self, from: data)
        try validate(marks)
        return marks
    }

    // Read before every mutation. Never overwrite an unreadable archive.
    func append(_ mark: LessonMistake) throws -> [LessonMistake] {
        var marks = try read()
        marks.insert(mark, at: 0)
        try write(marks)
        return marks
    }

    func refine(id: UUID, detail: MistakeWordDetail) throws -> [LessonMistake] {
        var marks = try read()
        guard let index = marks.firstIndex(where: { $0.id == id }), detail.valid else {
            throw ArchiveError.invalid
        }
        marks[index].wordDetail = detail
        try write(marks)
        return marks
    }

    func remove(id: UUID) throws -> [LessonMistake] {
        var marks = try read()
        marks.removeAll { $0.id == id }
        try write(marks)
        return marks
    }

    private func write(_ marks: [LessonMistake]) throws {
        try validate(marks)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(marks).write(to: url, options: .atomic)
    }
}

// Keep the original bookmark and subtitle snapshot intact. Word selection is optional.
struct MistakeWordDetail: Codable, Equatable {
    let russian: MistakeCue?
    let english: MistakeCue
    let selectedIndices: [Int]

    static func words(in text: String) -> [String] {
        let pattern = "[A-Za-z]+(?:['’\\-][A-Za-z]+)*"
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        return regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { match in
            Range(match.range, in: text).map { String(text[$0]) }
        }
    }

    var words: [String] { Self.words(in: english.text) }
    var selectedWords: [String] { selectedIndices.compactMap { words.indices.contains($0) ? words[$0] : nil } }
    var valid: Bool {
        english.valid && (russian?.valid ?? true) && !selectedIndices.isEmpty &&
        selectedIndices == Array(Set(selectedIndices)).sorted() &&
        selectedIndices.allSatisfy { words.indices.contains($0) }
    }
}

struct MistakeWordOptions {
    let russian: [MistakeCue]
    let english: [MistakeCue]
    let suggestedRussian: Int?
    let suggestedEnglish: Int?

    private static func hasRussian(_ text: String) -> Bool {
        text.range(of: "[А-Яа-яЁё]", options: .regularExpression) != nil
    }

    init(mark: LessonMistake, track: SubtitleTrack?) {
        let reference = mark.cue?.start ?? mark.playbackTime
        var nearby = (track?.cues ?? []).filter { $0.end >= reference - 45 && $0.start <= reference + 75 }.map {
            MistakeCue(start: $0.start, end: $0.end, text: $0.text, match: .selected)
        }
        // Old snapshots and previously refined choices remain selectable even if SRT changes.
        for cue in [mark.cue, mark.wordDetail?.russian, mark.wordDetail?.english].compactMap({ $0 }) {
            if !nearby.contains(where: { Self.same($0, cue) }) { nearby.append(cue) }
        }
        nearby.sort { $0.start == $1.start ? $0.end < $1.end : $0.start < $1.start }
        let ru = nearby.filter { Self.hasRussian($0.text) }
        let en = nearby.filter { !MistakeWordDetail.words(in: $0.text).isEmpty }
        russian = ru
        english = en
        func exact(_ cue: MistakeCue?, in items: [MistakeCue]) -> Int? {
            guard let cue = cue else { return nil }
            return items.firstIndex { Self.same($0, cue) }
        }
        let originalEnglish = exact(mark.cue, in: en)
        let currentEnglish = originalEnglish.flatMap { !Self.hasRussian(en[$0].text) ? $0 : nil }
        // A complete-looking English cue after the prompt outranks isolated words.
        // This is only a suggestion; the user can choose another nearby cue.
        let after = en.indices.filter { en[$0].start >= reference && !Self.hasRussian(en[$0].text) }
        let answer = exact(mark.wordDetail?.english, in: en) ?? currentEnglish ??
            after.first { MistakeWordDetail.words(in: en[$0].text).count >= 2 } ?? after.first ??
            en.indices.min { abs(en[$0].start - reference) < abs(en[$1].start - reference) }
        suggestedEnglish = answer
        let before = answer.map { en[$0].start } ?? reference
        suggestedRussian = exact(mark.wordDetail?.russian, in: ru) ?? exact(mark.cue, in: ru) ??
            ru.indices.last { ru[$0].start <= min(reference, before) }
    }

    private static func same(_ a: MistakeCue, _ b: MistakeCue) -> Bool {
        a.start == b.start && a.end == b.end && a.text == b.text
    }
}
