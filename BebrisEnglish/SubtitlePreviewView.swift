import SwiftUI
import Foundation

struct SubtitlePreview: Identifiable {
    let id = UUID()
    let lessonID: String
    let title: String
    let time: Double
    let hasAudio: Bool
    let result: Result<SubtitleTrack, Error>
}

@MainActor
struct SubtitlePreviewView: View {
    let preview: SubtitlePreview
    @ObservedObject var model: LessonPlayer
    @ObservedObject var mistakes: MistakeStore
    @Environment(\.dismiss) private var dismiss
    @State private var browsingIndex: Int?
    @State private var markNotice: String?
    @State private var markError: String?
    @State private var wordReview: MistakeReview?

    // Follow the same published AVAudioPlayer position as the main player.
    // Never use the position of a different lesson with this subtitle track.
    private var sameLesson: Bool { model.selected == preview.lessonID }
    private var playbackTime: Double { sameLesson ? model.position : preview.time }
    private var hasAudio: Bool { sameLesson ? model.ready : preview.hasAudio }

    private var track: SubtitleTrack? { try? preview.result.get() }
    private var anchor: SubtitleAnchor? { track?.anchor(at: playbackTime) }
    private var displayIndex: Int? { browsingIndex ?? anchor?.index }

    private func mark(_ cue: SubtitleCue) {
        guard sameLesson, model.ready else { return }
        model.synchronizePlaybackState()
        let item = LessonMistake(lessonID: preview.lessonID, videoID: model.currentEntry?.videoID,
                                 lessonTitle: preview.title, playbackTime: model.position,
                                 cue: MistakeCue(cue: cue, match: .selected))
        do {
            try mistakes.add(item)
            markNotice = "Ошибка сохранена · " + mistakeClock(cue.start)
            wordReview = MistakeReview(mark: item, track: track)
        } catch {
            markNotice = nil
            markError = error.localizedDescription
        }
    }

    private func clock(_ time: Double) -> String {
        guard time.isFinite, time >= 0, time < Double(Int.max / 1000) else { return "—" }
        let ms = Int((time * 1000).rounded())
        return String(format: "%02d:%02d.%03d", ms / 60000, (ms / 1000) % 60, ms % 1000)
    }

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                List {
                    Section {
                        Text(preview.title).font(.headline)
                        Label("Позиция: " + clock(playbackTime), systemImage: "clock")
                            .font(.subheadline.monospacedDigit())
                        Label(browsingIndex == nil ? "Автосинхронизация" : "Ручной просмотр",
                              systemImage: browsingIndex == nil ? "link" : "hand.raised")
                            .font(.caption).foregroundStyle(.secondary)
                        if let notice = markNotice {
                            Label(notice, systemImage: "checkmark.circle.fill")
                                .font(.caption).foregroundStyle(.green)
                        }
                        if !hasAudio {
                            Text("Аудио не загружено. Показано начало урока.")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Text("Исходный текст автоматического распознавания. Возможны ошибки и расхождения времени с локальной версией аудио.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    switch preview.result {
                    case .failure(let error):
                        Section {
                            Label(error.localizedDescription, systemImage: "info.circle")
                            Text("Можно продолжать слушать урок без субтитров.")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    case .success(let track):
                        if let index = displayIndex {
                            Section {
                                ForEach(track.contextIndices(around: index), id: \.self) { i in
                                    let cue = track.cues[i]
                                    VStack(alignment: .leading, spacing: 5) {
                                        Text(clock(cue.start) + " – " + clock(cue.end))
                                            .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                                        if browsingIndex == nil && i == anchor?.index {
                                            Label(anchor?.active == true ? "Фрагмент по времени" : "Ближайший фрагмент (пауза)",
                                                  systemImage: "location.fill")
                                                .font(.caption).foregroundStyle(.orange)
                                        } else if browsingIndex == i {
                                            Label("Выбранный фрагмент", systemImage: "hand.raised.fill")
                                                .font(.caption).foregroundStyle(.orange)
                                        }
                                        Text(cue.text).textSelection(.enabled)
                                        Button { mark(cue) } label: {
                                            Label("Отметить этот фрагмент", systemImage: "flag")
                                                .font(.caption)
                                        }.buttonStyle(.borderless).disabled(!sameLesson || !hasAudio)
                                    }
                                    .listRowBackground(i == index ? Color.orange.opacity(0.10) : Color.clear)
                                    .id(i)
                                }
                                HStack {
                                    Button("Ранее") { browsingIndex = max(0, index - 3) }
                                        .disabled(index == 0)
                                    Spacer()
                                    Button("К позиции") { browsingIndex = nil }
                                        .disabled(browsingIndex == nil)
                                    Spacer()
                                    Button("Далее") { browsingIndex = min(track.cues.count - 1, index + 3) }
                                        .disabled(index == track.cues.count - 1)
                                }.buttonStyle(.borderless)
                            } header: {
                                Text("Фрагменты вокруг позиции")
                            } footer: {
                                Text("Всего: \(track.cues.count). Пропущено повреждённых блоков: \(track.skippedBlocks).")
                            }
                        } else {
                            Text("Текущая позиция недоступна.")
                        }
                    }
                }
                // Scroll only when the displayed cue changes, not on every timer tick.
                .onChange(of: displayIndex) { index in
                    if let index = index { proxy.scrollTo(index, anchor: .center) }
                }
            }
            .navigationTitle("Субтитры")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    if displayIndex != nil {
                        Button(browsingIndex == nil ? "Фиксировать" : "К позиции") {
                            if browsingIndex == nil { browsingIndex = anchor?.index }
                            else { browsingIndex = nil }
                        }
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Закрыть") { dismiss() }
                }
            }
            .sheet(item: $wordReview) { review in
                MistakeWordReviewView(review: review, store: mistakes)
            }
            .alert("Не удалось сохранить ошибку",
                   isPresented: Binding(get: { markError != nil }, set: { if !$0 { markError = nil } })) {
                Button("OK") { markError = nil }
            } message: { Text(markError ?? "") }
            .onChange(of: model.selected) { lessonID in
                if lessonID != preview.lessonID { dismiss() }
            }
        }
    }
}
