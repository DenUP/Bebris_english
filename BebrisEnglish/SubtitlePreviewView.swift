import SwiftUI
import Foundation

struct SubtitlePreview: Identifiable {
    let id = UUID()
    let title: String
    let time: Double
    let hasAudio: Bool
    let result: Result<SubtitleTrack, Error>
}

struct SubtitlePreviewView: View {
    let preview: SubtitlePreview
    @Environment(\.dismiss) private var dismiss
    @State private var browsingIndex: Int?

    private func clock(_ time: Double) -> String {
        guard time.isFinite, time >= 0, time < Double(Int.max / 1000) else { return "—" }
        let ms = Int((time * 1000).rounded())
        return String(format: "%02d:%02d.%03d", ms / 60000, (ms / 1000) % 60, ms % 1000)
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text(preview.title).font(.headline)
                    Label("Позиция при открытии: " + clock(preview.time), systemImage: "clock")
                        .font(.subheadline.monospacedDigit())
                    if !preview.hasAudio {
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
                    if let anchor = track.anchor(at: preview.time) {
                        let index = browsingIndex ?? anchor.index
                        Section {
                            ForEach(track.contextIndices(around: index), id: \.self) { i in
                                let cue = track.cues[i]
                                VStack(alignment: .leading, spacing: 5) {
                                    Text(clock(cue.start) + " – " + clock(cue.end))
                                        .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                                    if i == anchor.index {
                                        Label(anchor.active ? "Фрагмент по времени" : "Ближайший фрагмент (пауза)",
                                              systemImage: "location.fill")
                                            .font(.caption).foregroundStyle(.orange)
                                    }
                                    Text(cue.text).textSelection(.enabled)
                                }
                                .listRowBackground(i == anchor.index ? Color.orange.opacity(0.10) : Color.clear)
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
            .navigationTitle("Субтитры")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Закрыть") { dismiss() }
                }
            }
        }
    }
}
