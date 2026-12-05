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

    var valid: Bool {
        !lessonID.isEmpty && playbackTime.isFinite && playbackTime >= 0 &&
        createdAt.timeIntervalSinceReferenceDate.isFinite && (cue?.valid ?? true)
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
