import Foundation

@main
struct LessonSubtitlesTests {
    static func main() throws {
        let sample = "\u{FEFF}2\r\n00:00:04,000 --> 00:00:06,000\r\nSecond line\r\n\r\n1\r\n00:00:01,000 --> 00:00:03,000\r\nПример\r\nExample\r\n\r\n3\r\n00:00:06.000 --> 00:00:07.500\r\nNext\r\n\r\n4\r\n00:00:09,000 --> 00:00:08,000\r\nBad\r\n\r\n5\r\n00:61:00,000 --> 00:62:00,000\r\nBad"
        let track = try SubtitleTrack(srt: sample)
        precondition(track.cues.count == 3 && track.skippedBlocks == 2)
        precondition(track.cues[0].text == "Пример\nExample")
        precondition(track.cues[2].end == 7.5)
        precondition(track.anchor(at: 1) == SubtitleAnchor(index: 0, active: true))
        precondition(track.anchor(at: 3.5) == SubtitleAnchor(index: 0, active: false))
        precondition(track.anchor(at: 3.8) == SubtitleAnchor(index: 1, active: false))
        precondition(track.anchor(at: 6) == SubtitleAnchor(index: 2, active: true))
        precondition(track.anchor(at: 0) == SubtitleAnchor(index: 0, active: false))
        precondition(track.anchor(at: 8) == SubtitleAnchor(index: 2, active: false))
        precondition(track.anchor(at: .nan) == nil && track.anchor(at: -1) == nil)
        precondition(track.contextIndices(around: 0) == [0, 1, 2])
        precondition(track.contextIndices(around: 2, radius: 1) == [1, 2])
        precondition(track.contextIndices(around: 3).isEmpty)
        let overlap = try SubtitleTrack(srt: "00:00:01,000 --> 00:00:04,000\nA\n\n00:00:02,000 --> 00:00:03,000\nB")
        precondition(overlap.anchor(at: 2.5) == SubtitleAnchor(index: 1, active: true))
        precondition(overlap.anchor(at: 3.5) == SubtitleAnchor(index: 0, active: true))
        do { _ = try SubtitleTrack(srt: "not a subtitle"); preconditionFailure("accepted invalid SRT") }
        catch SubtitleError.invalid {}
        do { _ = try SubtitleTrack.load(videoID: "../private"); preconditionFailure("accepted invalid ID") }
        catch SubtitleError.missing {}
        print("LessonSubtitles: 17 checks passed")
        if CommandLine.arguments.count > 1 {
            let real = try SubtitleTrack(srt: String(contentsOfFile: CommandLine.arguments[1], encoding: .utf8))
            print("Local SRT: \(real.cues.count) cues, \(real.skippedBlocks) skipped, last end \(real.cues.last!.end)s")
            for time in [0.75, 903.0, 920.0, 2169.6] {
                guard let anchor = real.anchor(at: time) else { preconditionFailure("missing anchor") }
                print("\(time)s: index \(anchor.index), active=\(anchor.active), context=\(real.contextIndices(around: anchor.index).count)")
            }
        }
    }
}
