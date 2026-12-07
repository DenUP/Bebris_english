import Foundation

struct SubtitleCue: Identifiable, Equatable {
    let id: Int
    let start: Double
    let end: Double
    let text: String
}

struct SubtitleAnchor: Equatable {
    let index: Int
    let active: Bool
}

enum SubtitleError: LocalizedError {
    case missing, invalid
    var errorDescription: String? {
        switch self {
        case .missing: return "Для этого урока нет встроенных субтитров."
        case .invalid: return "Не удалось прочитать SRT: нет корректных фрагментов."
        }
    }
}

struct SubtitleTrack {
    let cues: [SubtitleCue]
    let skippedBlocks: Int

    static func load(videoID: String, bundle: Bundle = .main) throws -> SubtitleTrack {
        guard videoID.range(of: "^[A-Za-z0-9_-]{11}$", options: .regularExpression) != nil,
              let url = bundle.url(forResource: videoID, withExtension: "srt", subdirectory: "PrivateSubtitles") else {
            throw SubtitleError.missing
        }
        return try SubtitleTrack(srt: String(contentsOf: url, encoding: .utf8))
    }

    // Optional local exercise windows are NOT speech subtitles. The normal
    // subtitle preview continues to use load(videoID:), never these windows.
    static func loadPractice(videoID: String, bundle: Bundle = .main) -> SubtitleTrack? {
        guard videoID.range(of: "^[A-Za-z0-9_-]{11}$", options: .regularExpression) != nil,
              let url = bundle.url(forResource: videoID + ".practice", withExtension: "srt", subdirectory: "PrivateSubtitles"),
              let source = try? String(contentsOf: url, encoding: .utf8),
              let track = try? SubtitleTrack(srt: source),
              track.skippedBlocks == 0 else { return nil }
        return track
    }

    func activePracticeCue(at time: Double) -> SubtitleCue? {
        guard time.isFinite, time >= 0, skippedBlocks == 0 else { return nil }
        let active = cues.filter { $0.start <= time && time < $0.end }
        guard active.count == 1, let cue = active.first,
              cue.text.range(of: "[A-Za-z]", options: .regularExpression) != nil,
              cue.text.range(of: "\\p{Cyrillic}", options: .regularExpression) == nil else { return nil }
        return cue
    }

    init(srt: String) throws {
        var source = srt.replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        if source.hasPrefix("\u{FEFF}") { source.removeFirst() }
        var blocks = [[String]]()
        var block = [String]()
        for line in source.components(separatedBy: "\n") {
            if line.trimmingCharacters(in: .whitespaces).isEmpty {
                if !block.isEmpty { blocks.append(block); block = [] }
            } else { block.append(line) }
        }
        if !block.isEmpty { blocks.append(block) }
        var parsed = [SubtitleCue]()
        var skipped = 0
        for (index, lines) in blocks.enumerated() {
            let first = lines[0].trimmingCharacters(in: .whitespaces)
            let timingIndex = first.range(of: "^[0-9]+$", options: .regularExpression) != nil ? 1 : 0
            guard lines.count > timingIndex + 1 else { skipped += 1; continue }
            let parts = lines[timingIndex].components(separatedBy: "-->")
            guard parts.count == 2,
                  let start = Self.timestamp(parts[0]), let end = Self.timestamp(parts[1]),
                  end > start else { skipped += 1; continue }
            let text = lines.dropFirst(timingIndex + 1).joined(separator: "\n")
            guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { skipped += 1; continue }
            parsed.append(SubtitleCue(id: index, start: start, end: end, text: text))
        }
        guard !parsed.isEmpty else { throw SubtitleError.invalid }
        cues = parsed.sorted { $0.start == $1.start ? $0.id < $1.id : $0.start < $1.start }
        skippedBlocks = skipped
    }

    private static func timestamp(_ raw: String) -> Double? {
        let value = raw.trimmingCharacters(in: .whitespaces)
        guard value.range(of: "^[0-9]{2,6}:[0-9]{2}:[0-9]{2}[,.][0-9]{3}$", options: .regularExpression) != nil else { return nil }
        let fields = value.replacingOccurrences(of: ",", with: ":")
            .replacingOccurrences(of: ".", with: ":").split(separator: ":")
        guard fields.count == 4, let h = Int(fields[0]), let m = Int(fields[1]),
              let s = Int(fields[2]), let ms = Int(fields[3]), m < 60, s < 60 else { return nil }
        return Double(h) * 3600 + Double(m) * 60 + Double(s) + Double(ms) / 1000
    }

    // Half-open intervals: at a shared boundary the next cue is active.
    // In a gap return the closest cue, explicitly marked as not active.
    func anchor(at time: Double) -> SubtitleAnchor? {
        guard time.isFinite, time >= 0 else { return nil }
        if let index = cues.lastIndex(where: { $0.start <= time && time < $0.end }) {
            return SubtitleAnchor(index: index, active: true)
        }
        func distance(_ cue: SubtitleCue) -> Double {
            time < cue.start ? cue.start - time : time - cue.end
        }
        guard let index = cues.indices.min(by: {
            let a = distance(cues[$0]), b = distance(cues[$1])
            return a == b ? $0 < $1 : a < b
        }) else { return nil }
        return SubtitleAnchor(index: index, active: false)
    }

    func contextIndices(around index: Int, radius: Int = 3) -> [Int] {
        guard cues.indices.contains(index), radius >= 0 else { return [] }
        let lower = index - min(radius, index)
        let upper = index + min(radius, cues.count - 1 - index)
        return Array(lower...upper)
    }
}
