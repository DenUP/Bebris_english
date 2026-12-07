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
                        if let russian = detail.russian { Text(russian.text) }
                        Text(detail.english.text).textSelection(.enabled)
                        Text("Ответ: " + mistakeClock(detail.english.start))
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

    init(mark: LessonMistake, track: SubtitleTrack? = nil) {
        self.mark = mark
        let source = track ?? mark.videoID.flatMap { try? SubtitleTrack.load(videoID: $0) }
        options = MistakeWordOptions(mark: mark, track: source)
    }
}

@MainActor
struct MistakeWordReviewView: View {
    let review: MistakeReview
    @ObservedObject var store: MistakeStore
    @Environment(\.dismiss) private var dismiss
    @State private var russianIndex: Int?
    @State private var englishIndex: Int?
    @State private var selected: Set<Int>
    @State private var error: String?

    init(review: MistakeReview, store: MistakeStore) {
        self.review = review
        self.store = store
        _russianIndex = State(initialValue: review.mark.wordDetail != nil && review.mark.wordDetail?.russian == nil
                              ? nil : review.options.suggestedRussian)
        _englishIndex = State(initialValue: review.options.suggestedEnglish)
        _selected = State(initialValue: Set(review.mark.wordDetail?.selectedIndices ?? []))
    }

    private var russian: MistakeCue? {
        russianIndex.flatMap { review.options.russian.indices.contains($0) ? review.options.russian[$0] : nil }
    }
    private var english: MistakeCue? {
        englishIndex.flatMap { review.options.english.indices.contains($0) ? review.options.english[$0] : nil }
    }
    private var words: [String] { english.map { MistakeWordDetail.words(in: $0.text) } ?? [] }
    private var detail: MistakeWordDetail? {
        guard let english = english else { return nil }
        let value = MistakeWordDetail(russian: russian, english: english, selectedIndices: selected.sorted())
        return value.valid ? value : nil
    }

    private func shortTime(_ time: Double) -> String {
        String(mistakeClock(time).split(separator: ".").first ?? "")
    }

    private func save() {
        guard let detail = detail else { return }
        do {
            try store.refine(review.mark.id, detail: detail)
            dismiss()
        } catch { self.error = error.localizedDescription }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Text(review.mark.lessonTitle).font(.subheadline).foregroundStyle(.secondary)
                    Text("Отметка: " + shortTime(review.mark.playbackTime))
                        .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    Text(russian?.text ?? "Русская фраза не выбрана")
                        .font(.title3.weight(.semibold))
                    if !review.options.russian.isEmpty {
                        Menu {
                            Button("Без русской фразы") { russianIndex = nil }
                            ForEach(review.options.russian.indices, id: \.self) { i in
                                Button(shortTime(review.options.russian[i].start) + " · " + review.options.russian[i].text) {
                                    russianIndex = i
                                }
                            }
                        } label: { Label("Другая русская фраза", systemImage: "chevron.up.chevron.down") }
                        .font(.caption)
                    }
                    Divider()
                    if let english = english {
                        Text("В каком слове ты ошибся?").font(.subheadline)
                        Text(english.text).font(.headline).textSelection(.enabled)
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
                        Text("Время ответа: " + shortTime(english.start))
                            .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    } else {
                        Text("Английский фрагмент не найден. Отметка времени уже сохранена.")
                            .foregroundStyle(.secondary)
                    }
                    if !review.options.english.isEmpty {
                        Menu {
                            ForEach(review.options.english.indices, id: \.self) { i in
                                Button(shortTime(review.options.english[i].start) + " · " + review.options.english[i].text) {
                                    if englishIndex != i {
                                        englishIndex = i
                                        selected.removeAll()
                                    }
                                }
                            }
                        } label: { Label("Другой английский фрагмент", systemImage: "chevron.up.chevron.down") }
                        .font(.caption)
                    }
                    Text("Фрагменты подобраны по времени. Проверь, что это нужное предложение: автоматические субтитры могут ошибаться.")
                        .font(.caption).foregroundStyle(.secondary)
                    Button(action: save) {
                        Text("Сохранить и продолжить").frame(maxWidth: .infinity, minHeight: 44)
                    }.buttonStyle(.borderedProminent).disabled(detail == nil)
                    Button("Разобрать позже") { dismiss() }
                        .frame(maxWidth: .infinity)
                }.padding(20)
            }
            .navigationTitle("Работа над ошибками")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Закрыть") { dismiss() }
                }
            }
            .alert("Не удалось сохранить слова", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                Button("OK") { error = nil }
            } message: { Text(error ?? "") }
        }.tint(.orange)
    }
}
