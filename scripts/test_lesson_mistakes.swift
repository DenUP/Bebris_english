import Foundation

@main
struct LessonMistakeTests {
    static func main() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let archive = MistakeArchive(url: folder.appendingPathComponent("marks-v1.json"))
        func check(_ condition: Bool) { precondition(condition) }
        check(try archive.read().isEmpty)
        let first = LessonMistake(lessonID: "p:10", videoID: "EJEKg2lkjW4", lessonTitle: "Урок", playbackTime: 903.25, cue: nil)
        check(try archive.append(first) == [first])
        check(try archive.read() == [first])
        let cue = MistakeCue(start: 920, end: 922.5, text: "Example.\nПример.", match: .selected)
        let second = LessonMistake(lessonID: "p:10", videoID: "EJEKg2lkjW4", lessonTitle: "Урок", playbackTime: 903.25, cue: cue)
        check(try archive.append(second) == [second, first])
        let reopened = MistakeArchive(url: archive.url)
        check(try reopened.read() == [second, first])
        check(try reopened.read().first?.cue?.start == 920)
        check(try reopened.read().first?.playbackTime == 903.25)
        do { _ = try reopened.append(second); preconditionFailure("duplicate ID accepted") } catch MistakeArchive.ArchiveError.invalid {}
        let invalid = LessonMistake(lessonID: "p:10", videoID: nil, lessonTitle: "Урок", playbackTime: -.infinity, cue: nil)
        do { _ = try reopened.append(invalid); preconditionFailure("invalid time accepted") } catch MistakeArchive.ArchiveError.invalid {}
        let badCue = MistakeCue(start: 10, end: 9, text: "Bad", match: .nearest)
        let invalidCue = LessonMistake(lessonID: "p:10", videoID: nil, lessonTitle: "Урок", playbackTime: 0, cue: badCue)
        do { _ = try reopened.append(invalidCue); preconditionFailure("invalid cue accepted") } catch MistakeArchive.ArchiveError.invalid {}
        check(try reopened.read() == [second, first])
        check(try reopened.remove(id: second.id) == [first])
        check(try reopened.read() == [first])
        let corrupt = Data("invalid archive".utf8)
        try corrupt.write(to: archive.url)
        do { _ = try reopened.append(second); preconditionFailure("overwrote corrupt file") } catch is DecodingError {}
        check(try Data(contentsOf: archive.url) == corrupt)
        do { _ = try reopened.remove(id: first.id); preconditionFailure("deleted corrupt file") } catch is DecodingError {}
        check(try Data(contentsOf: archive.url) == corrupt)
        print("LessonMistakes: 17 checks passed")
    }
}
