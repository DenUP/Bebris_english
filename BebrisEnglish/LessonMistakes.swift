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
        text.range(of: "\\p{Cyrillic}", options: .regularExpression) != nil
    }

    // Keep contiguous English fragments, including English lines in bilingual cues.
    // Never concatenate isolated words across Russian text or invent a new time.
    private static func englishFragments(_ cue: MistakeCue) -> [MistakeCue] {
        guard hasRussian(cue.text) else {
            return MistakeWordDetail.words(in: cue.text).isEmpty ? [] : [cue]
        }
        return cue.text.components(separatedBy: .newlines).flatMap { line -> [MistakeCue] in
            let mixed = hasRussian(line)
            let runs = line.replacingOccurrences(of: "\\p{Cyrillic}+", with: "\n", options: .regularExpression)
                .components(separatedBy: .newlines)
            return runs.compactMap { run in
                let text = run.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ",:;–—-")))
                let words = MistakeWordDetail.words(in: text)
                guard words.count >= (mixed ? 2 : 1) else { return nil }
                return MistakeCue(start: cue.start, end: cue.end, text: text, match: cue.match)
            }
        }
    }

    init(mark: LessonMistake, track: SubtitleTrack?, practice: SubtitleTrack? = nil) {
        // A manually selected subtitle is intentional. Automatic bookmarks always
        // use the actual playback time, never the start of a distant nearest cue.
        let reference = mark.cue?.match == .selected ? (mark.cue?.start ?? mark.playbackTime) : mark.playbackTime
        let nearby = (track?.cues ?? []).filter { $0.end >= reference - 45 && $0.start <= reference + 75 }.map {
            MistakeCue(start: $0.start, end: $0.end, text: $0.text, match: .selected)
        }
        var raw = nearby
        if let cue = mark.cue, cue.match != .nearest || (cue.end >= reference - 45 && cue.start <= reference + 75),
           !raw.contains(where: { Self.same($0, cue) }) { raw.append(cue) }
        let ru = raw.filter { Self.hasRussian($0.text) }
        var en = [MistakeCue]()
        for cue in raw.flatMap({ Self.englishFragments($0) }) {
            if !en.contains(where: { Self.same($0, cue) }) { en.append(cue) }
        }
        // A curated exercise window covers the prompt/answer period, not the
        // spoken cue. It takes precedence only within its explicit interval.
        let practiceCue = practice?.activePracticeCue(at: reference).map {
            MistakeCue(start: $0.start, end: $0.end, text: $0.text, match: .selected)
        }
        if let item = practiceCue, !en.contains(where: { Self.same($0, item) }) { en.append(item) }
        // Preserve already-saved details exactly, including legacy mixed snapshots.
        if let saved = mark.wordDetail?.english, !en.contains(where: { Self.same($0, saved) }) { en.append(saved) }
        en.sort {
            if $0.start != $1.start { return $0.start < $1.start }
            if $0.end != $1.end { return $0.end < $1.end }
            return $0.text < $1.text
        }
        russian = ru
        english = en
        func exact(_ cue: MistakeCue?, in items: [MistakeCue]) -> Int? {
            guard let cue = cue else { return nil }
            return items.firstIndex { Self.same($0, cue) }
        }
        let active = en.indices.filter { en[$0].start <= reference && reference < en[$0].end }
        let chosen = mark.cue.flatMap { cue -> Int? in
            guard cue.match == .selected else { return nil }
            return exact(cue, in: en)
        }
        // No automatic jump to future answers. If the time is a gap or multiple
        // different fragments overlap, require a manual choice instead of guessing.
        let uniqueActive = Set(active.map { en[$0].text }).count == 1 ? active.last : nil
        suggestedEnglish = exact(mark.wordDetail?.english, in: en) ?? chosen ?? exact(practiceCue, in: en) ?? uniqueActive
        suggestedRussian = exact(mark.wordDetail?.russian, in: ru)
    }

    // Manual choices are ordered by interval distance, with past before future
    // on a tie. This is not an automatic selection.
    func nearestIndices(to time: Double) -> [Int] {
        func distance(_ cue: MistakeCue) -> Double {
            if time < cue.start { return cue.start - time }
            return max(0, time - cue.end)
        }
        return english.indices.sorted { a, b in
            let x = distance(english[a]), y = distance(english[b])
            if x != y { return x < y }
            return a < b
        }
    }

    private static func same(_ a: MistakeCue, _ b: MistakeCue) -> Bool {
        a.start == b.start && a.end == b.end && a.text == b.text
    }
}
