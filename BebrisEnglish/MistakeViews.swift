import SwiftUI
import Foundation

final class MistakeStore: ObservableObject {
    @Published private(set) var marks: [LessonMistake] = []
    @Published private(set) var readError: String?
    private let archive = MistakeArchive.local()

    init() { reload() }

    func reload() {
        do {
            marks = try archive.read()
            readError = nil
        } catch { readError = error.localizedDescription }
    }

    func add(_ mark: LessonMistake) throws {
        marks = try archive.append(mark)
        readError = nil
    }

    func refine(_ id: UUID, detail: MistakeWordDetail) throws {
        marks = try archive.refine(id: id, detail: detail)
        readError = nil
    }

    func remove(_ id: UUID) throws {
        marks = try archive.remove(id: id)
        readError = nil
    }
}

func mistakeClock(_ time: Double) -> String {
    guard time.isFinite, time >= 0, time < Double(Int.max / 1000) else { return "—" }
    let ms = Int((time * 1000).rounded())
    return String(format: "%d:%02d.%03d", ms / 60000, (ms / 1000) % 60, ms % 1000)
}

extension MistakeCue {
    init(cue: SubtitleCue, match: Match) {
        self.init(start: cue.start, end: cue.end, text: cue.text, match: match)
    }

    var matchDescription: String {
        switch match {
        case .active: return "Фрагмент по времени"
        case .nearest: return "Ближайший фрагмент (требует проверки)"
        case .selected: return "Выбранный вручную фрагмент"
        }
    }
}

@MainActor
struct MistakesView: View {
    @ObservedObject var store: MistakeStore
    @State private var removal: LessonMistake?
    @State private var wordReview: MistakeReview?
    @State private var error: String?

    var body: some View {
        List {
            Section {
                Text("Сохранённые отметки для будущего разбора. Текст субтитров не проверен и не считается правильным ответом.")
                    .font(.caption).foregroundStyle(.secondary)
                if let readError = store.readError {
                    Label("Не удалось прочитать ошибки: " + readError, systemImage: "exclamationmark.triangle")
                    Button("Перечитать") { store.reload() }
                } else if store.marks.isEmpty {
                    Text("Пока нет сохранённых ошибок. Отметь ошибку во время урока.")
                        .foregroundStyle(.secondary)
                }
            }
            ForEach(store.marks) { mark in
                VStack(alignment: .leading, spacing: 8) {
                    Text(mark.lessonTitle).font(.headline)
                    Text(mark.createdAt.formatted(date: .abbreviated, time: .shortened))
                        .font(.caption).foregroundStyle(.secondary)
                    Label("Отметка: " + mistakeClock(mark.playbackTime), systemImage: "flag")
                        .font(.subheadline.monospacedDigit())
                    if let detail = mark.wordDetail {
                        Text("Ошибка: " + detail.selectedWords.joined(separator: ", "))
                            .font(.headline).foregroundStyle(.orange)
                        Text(MistakeReview.englishText(detail.english)).textSelection(.enabled)
                        Text("Фрагмент: " + mistakeClock(detail.english.start))
                            .font(.caption).foregroundStyle(.secondary)
                    } else if let cue = mark.cue {
                        Text(cue.matchDescription + " · " + mistakeClock(cue.start) + " – " + mistakeClock(cue.end))
                            .font(.caption).foregroundStyle(.secondary)
                        Text(cue.text).textSelection(.enabled)
                    } else {
                        Text("Сохранено только время. Субтитры не найдены.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Button {
                        wordReview = MistakeReview(mark: mark)
                    } label: {
                        Label(mark.wordDetail == nil ? "Уточнить ошибку" : "Изменить отмеченные слова", systemImage: "flag")
                    }.font(.caption).buttonStyle(.borderless)
                    Button(role: .destructive) { removal = mark } label: {
                        Label("Удалить отметку", systemImage: "trash")
                    }.font(.caption).buttonStyle(.borderless)
                }
            }
        }
        .navigationTitle("Мои ошибки")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { store.reload() }
        .sheet(item: $wordReview) { review in
            MistakeWordReviewView(review: review, store: store)
        }
        .confirmationDialog("Удалить эту отметку?",
                            isPresented: Binding(get: { removal != nil }, set: { if !$0 { removal = nil } }),
                            titleVisibility: .visible, presenting: removal) { mark in
            Button("Удалить", role: .destructive) {
                do { try store.remove(mark.id) }
                catch { self.error = error.localizedDescription }
                removal = nil
            }
            Button("Отмена", role: .cancel) { removal = nil }
        }
        .alert("Не удалось удалить отметку",
               isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("OK") { error = nil }
        } message: { Text(error ?? "") }
    }
}

// The snapshot and candidates never follow the live playback clock.
struct MistakeReview: Identifiable {
    var id: UUID { mark.id }
    let mark: LessonMistake
    let options: MistakeWordOptions
    let practice: SubtitleTrack?

    init(mark: LessonMistake, track: SubtitleTrack? = nil) {
        self.mark = mark
        let source = track ?? mark.videoID.flatMap { try? SubtitleTrack.load(videoID: $0) }
        let localPractice = mark.videoID.flatMap { SubtitleTrack.loadPractice(videoID: $0) }
        practice = localPractice
        options = MistakeWordOptions(mark: mark, track: source, practice: localPractice)
    }

    private static func containsCyrillic(_ text: String) -> Bool {
        text.range(of: "\\p{Cyrillic}", options: .regularExpression) != nil
    }

    func isPractice(_ cue: MistakeCue) -> Bool {
        practice?.cues.contains { $0.start == cue.start && $0.end == cue.end && $0.text == cue.text } == true
    }

    var englishChoices: [MistakeCue] { options.english }
    var initialEnglishIndex: Int? { options.suggestedEnglish }
    var orderedIndices: [Int] {
        let reference = mark.cue?.match == .selected ? (mark.cue?.start ?? mark.playbackTime) : mark.playbackTime
        return options.nearestIndices(to: reference)
    }

    static func englishText(_ cue: MistakeCue) -> String {
        // Only for old mixed-language snapshots; never change the stored text or
        // token indices. New choices are complete, English-only SRT fragments.
        containsCyrillic(cue.text) ? MistakeWordDetail.words(in: cue.text).joined(separator: " ") : cue.text
    }
}

// Reusable English-only controls. The main player embeds them directly below
// the flag button; existing history/subtitle entry points may use a sheet.
@MainActor
struct MistakeWordEditor: View {
    let review: MistakeReview
    @ObservedObject var store: MistakeStore
    let onFinish: (Bool) -> Void
    @State private var englishIndex: Int?
    @State private var selected: Set<Int>
    @State private var error: String?

    init(review: MistakeReview, store: MistakeStore, onFinish: @escaping (Bool) -> Void) {
        self.review = review
        self.store = store
        self.onFinish = onFinish
        _englishIndex = State(initialValue: review.initialEnglishIndex)
        _selected = State(initialValue: Set(review.mark.wordDetail?.selectedIndices ?? []))
    }

    private var english: MistakeCue? {
        let choices = review.englishChoices
        return englishIndex.flatMap { choices.indices.contains($0) ? choices[$0] : nil }
    }
    private var words: [String] { english.map { MistakeWordDetail.words(in: $0.text) } ?? [] }
    private var detail: MistakeWordDetail? {
        guard let english = english else { return nil }
        // Keep any previously saved Russian context, but do not display or
        // auto-pair Russian text for new selections.
        let value = MistakeWordDetail(russian: review.mark.wordDetail?.russian,
                                      english: english, selectedIndices: selected.sorted())
        return value.valid ? value : nil
    }

    private func shortTime(_ time: Double) -> String {
        String(mistakeClock(time).split(separator: ".").first ?? "")
    }

    private func save() {
        guard let detail = detail else { return }
        do {
            try store.refine(review.mark.id, detail: detail)
            onFinish(true)
        } catch { self.error = error.localizedDescription }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Отметка: " + shortTime(review.mark.playbackTime))
                .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            if let english = english {
                Text(MistakeReview.englishText(english)).font(.headline).textSelection(.enabled)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 72), spacing: 8)], alignment: .leading, spacing: 8) {
                    ForEach(words.indices, id: \.self) { i in
                        Button {
                            if selected.contains(i) { selected.remove(i) } else { selected.insert(i) }
                        } label: {
                            Text(words[i])
                                .font(.body.weight(.medium))
                                .foregroundStyle(selected.contains(i) ? Color.orange : Color.primary)
                                .frame(maxWidth: .infinity, minHeight: 44)
                                .padding(.horizontal, 4)
                                .background(selected.contains(i) ? Color.orange.opacity(0.18) : Color.secondary.opacity(0.12),
                                            in: RoundedRectangle(cornerRadius: 9))
                                .overlay {
                                    RoundedRectangle(cornerRadius: 9)
                                        .strokeBorder(selected.contains(i) ? Color.orange : Color.clear, lineWidth: 1)
                                }
                        }.buttonStyle(.plain)
                            .accessibilityAddTraits(selected.contains(i) ? .isSelected : [])
                    }
                }
                Text((review.isPractice(english) ? "Учебный интервал: " : "Фрагмент: ") + shortTime(english.start) + " – " + shortTime(english.end))
                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            } else {
                Text(review.englishChoices.isEmpty
                     ? "Английские субтитры не найдены. Можно сохранить отметку времени."
                     : "На этой секунде нет однозначной английской фразы. Выбери нужный фрагмент.")
                    .font(.subheadline).foregroundStyle(.secondary)
                // Nearby suggestions are explicit choices, not automatic matches.
                ForEach(Array(review.orderedIndices.prefix(3)), id: \.self) { i in
                    let candidate = review.englishChoices[i]
                    Button {
                        englishIndex = i
                        selected.removeAll()
                    } label: {
                        HStack(alignment: .top) {
                            Text(MistakeReview.englishText(candidate))
                                .multilineTextAlignment(.leading)
                            Spacer()
                            Text(shortTime(candidate.start)).font(.caption.monospacedDigit())
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }.buttonStyle(.bordered)
                }
            }
            if !review.englishChoices.isEmpty {
                Menu {
                    ForEach(review.orderedIndices, id: \.self) { i in
                        Button(shortTime(review.englishChoices[i].start) + " · " + MistakeReview.englishText(review.englishChoices[i])) {
                            if englishIndex != i {
                                englishIndex = i
                                selected.removeAll()
                            }
                        }
                    }
                } label: { Label(english == nil ? "Все ближайшие предложения" : "Другое предложение", systemImage: "chevron.up.chevron.down") }
                .font(.caption)
            }
            Button(action: save) {
                Text("Сохранить").frame(maxWidth: .infinity, minHeight: 36)
            }.buttonStyle(.borderedProminent).disabled(detail == nil)
            Button("Разобрать позже") { onFinish(false) }
                .font(.subheadline).frame(maxWidth: .infinity)
                .buttonStyle(.plain).foregroundStyle(.orange)
        }
        .tint(.orange)
        .alert("Не удалось сохранить слова", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("OK") { error = nil }
        } message: { Text(error ?? "") }
    }
}

@MainActor
struct MistakeWordReviewView: View {
    let review: MistakeReview
    @ObservedObject var store: MistakeStore
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                MistakeWordEditor(review: review, store: store) { _ in dismiss() }
                    .id(review.id)
                    .padding(20)
            }
            .navigationTitle("Работа над ошибками")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Закрыть") { dismiss() }
                }
            }
        }.tint(.orange)
    }
}
