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
                    if let cue = mark.cue {
                        Text(cue.matchDescription + " · " + mistakeClock(cue.start) + " – " + mistakeClock(cue.end))
                            .font(.caption).foregroundStyle(.secondary)
                        Text(cue.text).textSelection(.enabled)
                    } else {
                        Text("Сохранено только время. Субтитры не найдены.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Button(role: .destructive) { removal = mark } label: {
                        Label("Удалить отметку", systemImage: "trash")
                    }.font(.caption).buttonStyle(.borderless)
                }
            }
        }
        .navigationTitle("Мои ошибки")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { store.reload() }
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
