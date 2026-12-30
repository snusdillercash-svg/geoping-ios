import CoreLocation
import SwiftUI

struct ContentView: View {
    var body: some View {
        TabView {
            DashboardView()
                .tabItem {
                    Label("Геопозиция", systemImage: "location.fill")
                }

            SettingsView()
                .tabItem {
                    Label("Настройки", systemImage: "gearshape.fill")
                }
        }
    }
}

struct DashboardView: View {
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var tracker: LocationTracker

    private var permissionText: String {
        switch tracker.authorizationStatus {
        case .authorizedAlways:
            return "Разрешено «Всегда» (фон работает)"
        case .authorizedWhenInUse:
            return "Только при использовании — включите «Всегда» для фона"
        case .denied, .restricted:
            return "Доступ запрещён — включите в Настройках iOS"
        case .notDetermined:
            return "Разрешение ещё не выдано"
        @unknown default:
            return "Неизвестный статус"
        }
    }

    private var permissionColor: Color {
        switch tracker.authorizationStatus {
        case .authorizedAlways:
            return .green
        case .authorizedWhenInUse, .notDetermined:
            return .orange
        default:
            return .red
        }
    }

    var body: some View {
        NavigationStack {
            List {
                // Status & Main Controls
                Section {
                    HStack(spacing: 12) {
                        Circle()
                            .fill(tracker.isTracking ? Color.green : Color.gray)
                            .frame(width: 14, height: 14)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(tracker.isTracking ? "Отслеживание активно" : "Отслеживание остановлено")
                                .font(.headline)
                            if let lastSent = tracker.lastSentDate {
                                Text("Последняя отправка: \(lastSent.formatted(date: .omitted, time: .standard))")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            } else {
                                Text("Координаты ещё не отправлялись")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                        if tracker.isSending {
                            ProgressView()
                        }
                    }
                    .padding(.vertical, 4)

                    Button {
                        if tracker.isTracking {
                            tracker.stopTracking()
                        } else {
                            tracker.startTracking()
                        }
                    } label: {
                        HStack {
                            Spacer()
                            Image(systemName: tracker.isTracking ? "stop.fill" : "play.fill")
                            Text(tracker.isTracking ? "Остановить отслеживание" : "Включить отслеживание")
                                .fontWeight(.semibold)
                            Spacer()
                        }
                        .padding(.vertical, 6)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(tracker.isTracking ? .red : .blue)
                    .disabled(!settings.isConfigured && !tracker.isTracking)

                    Button {
                        tracker.sendCurrentLocationNow()
                    } label: {
                        HStack {
                            Spacer()
                            Image(systemName: "paperplane.fill")
                            Text("Отправить геопозицию сейчас")
                            Spacer()
                        }
                    }
                    .disabled(!settings.isConfigured || tracker.isSending)
                }

                // Setup warning if token/chat missing
                if !settings.isConfigured {
                    Section {
                        Label("Откройте вкладку «Настройки» и введите Bot Token и Chat ID.", systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                            .font(.subheadline)
                    }
                }

                // Permissions banner
                Section("Доступ к геопозиции") {
                    HStack {
                        Image(systemName: tracker.authorizationStatus == .authorizedAlways ? "checkmark.shield.fill" : "exclamationmark.shield.fill")
                            .foregroundStyle(permissionColor)
                        Text(permissionText)
                            .font(.subheadline)
                    }

                    if tracker.authorizationStatus != .authorizedAlways {
                        Button(tracker.authorizationStatus == .denied ? "Открыть настройки iOS" : "Выдать разрешение «Всегда»") {
                            tracker.requestPermissions()
                        }
                    }
                }

                // Map preview
                Section("Текущая позиция") {
                    MapPreviewView(location: tracker.lastLocation)
                        .frame(height: 200)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                        .listRowInsets(EdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 12))

                    if let loc = tracker.lastLocation {
                        HStack {
                            Text("Координаты")
                            Spacer()
                            Text(String(format: "%.5f, %.5f", loc.coordinate.latitude, loc.coordinate.longitude))
                                .font(.caption.monospaced())
                                .foregroundStyle(.secondary)
                        }
                        HStack {
                            Text("Точность")
                            Spacer()
                            Text("±\(Int(loc.horizontalAccuracy.rounded())) м")
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                // Recent activity log
                Section("Журнал") {
                    if tracker.logs.isEmpty {
                        Text("Событий пока нет")
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(tracker.logs) { entry in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(entry.message)
                                    .font(.subheadline)
                                    .foregroundStyle(entry.isError ? .red : .primary)
                                Text(entry.date.formatted(date: .omitted, time: .standard))
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
            .navigationTitle("GeoPing")
        }
    }
}

struct SettingsView: View {
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var tracker: LocationTracker

    @State private var showToken: Bool = false
    @State private var statusBanner: String?
    @State private var statusIsError: Bool = false
    @State private var isBusy: Bool = false

    private let intervalOptions = [1, 5, 15, 30, 60]

    var body: some View {
        NavigationStack {
            Form {
                Section("Telegram-бот") {
                    HStack {
                        if showToken {
                            TextField("Bot Token (от @BotFather)", text: $settings.botToken)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .font(.callout.monospaced())
                        } else {
                            SecureField("Bot Token (от @BotFather)", text: $settings.botToken)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .font(.callout.monospaced())
                        }
                        Button {
                            showToken.toggle()
                        } label: {
                            Image(systemName: showToken ? "eye.slash" : "eye")
                                .foregroundStyle(.secondary)
                        }
                    }

                    TextField("Chat ID (например 123456789)", text: $settings.chatId)
                        .keyboardType(.numbersAndPunctuation)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()

                    Button {
                        detectChatId()
                    } label: {
                        HStack {
                            Image(systemName: "magnifyingglass")
                            Text("Найти Chat ID автоматически")
                            if isBusy {
                                Spacer()
                                ProgressView()
                            }
                        }
                    }
                    .disabled(settings.botToken.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isBusy)

                    Button {
                        runTest()
                    } label: {
                        HStack {
                            Image(systemName: "paperplane.circle.fill")
                            Text("Проверить бота (отправить тест)")
                        }
                    }
                    .disabled(!settings.isConfigured || isBusy)

                    if let banner = statusBanner {
                        Text(banner)
                            .font(.footnote)
                            .foregroundStyle(statusIsError ? .red : .green)
                    }
                }

                Section("Параметры отправки") {
                    TextField("Название телефона", text: $settings.deviceName)

                    Picker("Интервал отправки", selection: $settings.intervalMinutes) {
                        ForEach(intervalOptions, id: \.self) { mins in
                            Text("\(mins) мин").tag(mins)
                        }
                    }

                    VStack(alignment: .leading) {
                        HStack {
                            Text("Отправка при перемещении")
                            Spacer()
                            Text("\(Int(settings.minDistanceMeters)) м")
                                .foregroundStyle(.secondary)
                        }
                        Slider(value: $settings.minDistanceMeters, in: 25...500, step: 25)
                    }

                    Toggle("Максимальная точность GPS", isOn: $settings.highAccuracy)
                        .onChange(of: settings.highAccuracy) { _ in
                            tracker.applySettings()
                        }

                    Toggle("Присылать текст (заряд, ссылки)", isOn: $settings.sendDetailsText)
                }

                Section("Быстрая настройка (3 шага)") {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("1. Создайте бота в @BotFather (команда /newbot) и скопируйте токен сюда.")
                        Text("2. Откройте созданного бота в Telegram и нажмите «Start» (/start).")
                        Text("3. Нажмите «Найти Chat ID автоматически» — ID подставится сам.")
                        Text("4. На вкладке «Геопозиция» выдайте доступ «Всегда» и включите отслеживание.")
                    }
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 4)
                }
            }
            .navigationTitle("Настройки")
        }
    }

    private func detectChatId() {
        isBusy = true
        statusBanner = nil
        let token = settings.botToken
        Task {
            do {
                let chat = try await TelegramService.shared.detectLatestChatId(token: token)
                await MainActor.run {
                    settings.chatId = chat.chatId
                    statusBanner = "Найден чат: \(chat.label) (ID: \(chat.chatId))"
                    statusIsError = false
                    isBusy = false
                }
            } catch {
                await MainActor.run {
                    statusBanner = error.localizedDescription
                    statusIsError = true
                    isBusy = false
                }
            }
        }
    }

    private func runTest() {
        isBusy = true
        statusBanner = nil
        Task {
            let result = await tracker.sendTestMessage()
            await MainActor.run {
                switch result {
                case .success(let msg):
                    statusBanner = msg
                    statusIsError = false
                case .failure(let err):
                    statusBanner = err.localizedDescription
                    statusIsError = true
                }
                isBusy = false
            }
        }
    }
}
