import SwiftUI
import UserNotifications
import UIKit

struct SigningStatusView: View {
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL
    @State private var expiration = SigningProfile.installedExpiration()
    @State private var authorization: UNAuthorizationStatus = .notDetermined
    @State private var reminderError = false
    @State private var expanded = false

    private static let reminderIDs = ["signing.expiry.48h", "signing.expiry.24h", "signing.expiry.3h"]

    var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { context in
            if let date = expiration {
                let remaining = date.timeIntervalSince(context.date)
                let urgent = remaining <= 48 * 3600
                DisclosureGroup(isExpanded: $expanded) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Действует до " + date.formatted(date: .abbreviated, time: .shortened))
                            .font(.caption)
                        Text("Обнови подпись через Xcode (⌘R), не удаляя приложение. Проверь новую дату после установки.")
                            .font(.caption).foregroundStyle(.secondary)
                        reminderControl
                    }
                    .padding(.top, 6)
                } label: {
                    HStack(spacing: 9) {
                        Image(systemName: urgent ? "exclamationmark.triangle.fill" : "clock.badge.checkmark")
                            .foregroundStyle(urgent ? Color.orange : Color.green)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(SigningProfile.remaining(expiration: date, now: context.date))
                                .font(.subheadline.weight(.semibold))
                            Text(urgent ? "Обнови подпись заранее" : "Срок подписи iOS")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                .tint(urgent ? .orange : .secondary)
            } else {
                Label("Срок подписи не удалось определить", systemImage: "questionmark.circle")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 16))
        .task(id: scenePhase) {
            if scenePhase == .active { await refresh() }
        }
    }

    private var allowed: Bool {
        authorization == .authorized || authorization == .provisional || authorization == .ephemeral
    }

    @ViewBuilder
    private var reminderControl: some View {
        if allowed {
            Text(reminderError ? "Не удалось запланировать напоминания" : "Напоминания: за 2 дня, 1 день и 3 часа до окончания (если эти сроки ещё не прошли).")
                .font(.caption).foregroundStyle(.secondary)
        } else if authorization == .denied {
            Button("Разрешить уведомления в настройках iOS") {
                if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
            }.font(.caption)
        } else {
            Button("Включить напоминания") {
                Task {
                    do {
                        _ = try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
                        await refresh()
                    } catch { reminderError = true }
                }
            }.font(.caption)
            if reminderError {
                Text("Не удалось включить напоминания").font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    @MainActor
    private func refresh() async {
        let center = UNUserNotificationCenter.current()
        expiration = SigningProfile.installedExpiration()
        let settings = await center.notificationSettings()
        authorization = settings.authorizationStatus
        // Only replace our own pending requests; never touch other notifications.
        center.removePendingNotificationRequests(withIdentifiers: Self.reminderIDs)
        reminderError = false
        guard allowed, let expiration else { return }
        for (id, offset) in zip(Self.reminderIDs, SigningProfile.reminderOffsets) {
            let delay = expiration.addingTimeInterval(-offset).timeIntervalSinceNow
            guard delay > 1 else { continue }
            let content = UNMutableNotificationContent()
            content.title = "Bebris English — обнови подпись"
            content.body = offset == 48 * 3600 ? "До окончания профиля примерно 2 дня. Обнови приложение через Xcode заранее." :
                offset == 24 * 3600 ? "До окончания профиля примерно сутки. Обнови приложение через Xcode." :
                "До окончания профиля примерно 3 часа. Обнови приложение, чтобы не прерывать обучение."
            content.sound = .default
            let trigger = UNTimeIntervalNotificationTrigger(timeInterval: delay, repeats: false)
            do {
                try await center.add(UNNotificationRequest(identifier: id, content: content, trigger: trigger))
            } catch { reminderError = true }
        }
    }
}
