import CoreLocation
import Foundation
import UIKit

struct TrackingLogEntry: Identifiable {
    let id = UUID()
    let date: Date
    let message: String
    let isError: Bool
}

final class LocationTracker: NSObject, ObservableObject, CLLocationManagerDelegate {
    @Published var authorizationStatus: CLAuthorizationStatus
    @Published var isTracking: Bool = false
    @Published var lastLocation: CLLocation?
    @Published var lastSentDate: Date?
    @Published var lastSentLocation: CLLocation?
    @Published var isSending: Bool = false
    @Published var logs: [TrackingLogEntry] = []

    private let manager = CLLocationManager()
    private weak var settings: AppSettings?
    private var lastUpdateId: Int = 0
    private var lastPollDate: Date = .distantPast

    override init() {
        self.authorizationStatus = manager.authorizationStatus
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyBest
        manager.distanceFilter = 25
        manager.pausesLocationUpdatesAutomatically = false
        UIDevice.current.isBatteryMonitoringEnabled = true
    }

    func bind(settings: AppSettings) {
        self.settings = settings
        applySettings()
    }

    func applySettings() {
        guard let settings = settings else { return }
        manager.desiredAccuracy = settings.highAccuracy
            ? kCLLocationAccuracyBest
            : kCLLocationAccuracyNearestTenMeters
        manager.distanceFilter = max(10, settings.minDistanceMeters / 2)
    }

    func requestPermissions() {
        switch manager.authorizationStatus {
        case .notDetermined:
            manager.requestWhenInUseAuthorization()
        case .authorizedWhenInUse:
            manager.requestAlwaysAuthorization()
        case .denied, .restricted:
            openAppSettings()
        case .authorizedAlways:
            break
        @unknown default:
            manager.requestAlwaysAuthorization()
        }
    }

    func openAppSettings() {
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
        UIApplication.shared.open(url)
    }

    func startTracking() {
        guard let settings = settings else { return }
        guard settings.isConfigured else {
            appendLog("Сначала укажите Bot Token и Chat ID в настройках", isError: true)
            return
        }

        applySettings()
        settings.trackingEnabled = true

        if authorizationStatus == .notDetermined {
            manager.requestWhenInUseAuthorization()
        } else if authorizationStatus == .authorizedWhenInUse {
            manager.requestAlwaysAuthorization()
        }

        if authorizationStatus == .authorizedAlways || authorizationStatus == .authorizedWhenInUse {
            manager.allowsBackgroundLocationUpdates = true
            manager.showsBackgroundLocationIndicator = true
        }

        manager.startUpdatingLocation()
        if CLLocationManager.significantLocationChangeMonitoringAvailable() {
            manager.startMonitoringSignificantLocationChanges()
        }

        isTracking = true
        appendLog("Отслеживание запущено (интервал \(settings.intervalMinutes) мин)", isError: false)
    }

    func stopTracking() {
        settings?.trackingEnabled = false
        manager.stopUpdatingLocation()
        if CLLocationManager.significantLocationChangeMonitoringAvailable() {
            manager.stopMonitoringSignificantLocationChanges()
        }
        manager.allowsBackgroundLocationUpdates = false
        isTracking = false
        appendLog("Отслеживание остановлено", isError: false)
    }

    func sendCurrentLocationNow(reason: String = "Ручная отправка") {
        guard let settings = settings, settings.isConfigured else {
            appendLog("Не заданы Bot Token или Chat ID", isError: true)
            return
        }

        if let loc = lastLocation ?? manager.location {
            uploadLocation(loc, reason: reason)
        } else {
            appendLog("Определяем координаты…", isError: false)
            if authorizationStatus == .notDetermined {
                manager.requestWhenInUseAuthorization()
            }
            manager.requestLocation()
        }
    }

    func sendTestMessage() async -> Result<String, Error> {
        guard let settings = settings else {
            return .failure(TelegramError.invalidTokenOrChatId)
        }
        let name = TelegramService.escapeHTML(settings.deviceName)
        let text = "✅ <b>GeoPing подключён!</b>\n📱 Устройство: <b>\(name)</b>\n🔋 Заряд: \(batterySummary())\n\nКоманды в чате: <code>/loc</code> или <code>/where</code> — запросить свежую точку (пока приложение работает)."
        do {
            try await TelegramService.shared.sendMessage(
                token: settings.botToken,
                chatId: settings.chatId,
                htmlText: text
            )
            await MainActor.run {
                self.appendLog("Тестовое сообщение отправлено в Telegram", isError: false)
            }
            return .success("Тестовое сообщение отправлено!")
        } catch {
            await MainActor.run {
                self.appendLog("Ошибка теста: \(error.localizedDescription)", isError: true)
            }
            return .failure(error)
        }
    }

    // MARK: - CLLocationManagerDelegate

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status = manager.authorizationStatus
        DispatchQueue.main.async {
            self.authorizationStatus = status
            if status == .authorizedWhenInUse {
                // Prompt for Always so background tracking keeps working
                manager.requestAlwaysAuthorization()
            }
            if (status == .authorizedAlways || status == .authorizedWhenInUse) && self.isTracking {
                manager.allowsBackgroundLocationUpdates = true
                manager.showsBackgroundLocationIndicator = true
                manager.startUpdatingLocation()
            }
        }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let location = locations.last else { return }
        guard location.horizontalAccuracy >= 0 else { return }

        DispatchQueue.main.async {
            self.lastLocation = location
        }

        guard isTracking, let settings = settings, settings.isConfigured else { return }

        let now = Date()
        let intervalSeconds = TimeInterval(max(1, settings.intervalMinutes) * 60)
        let timeElapsed = lastSentDate.map { now.timeIntervalSince($0) } ?? .greatestFiniteMagnitude
        let movedDistance = lastSentLocation.map { location.distance(from: $0) } ?? .greatestFiniteMagnitude

        if lastSentDate == nil {
            uploadLocation(location, reason: "Старт отслеживания")
        } else if timeElapsed >= intervalSeconds {
            uploadLocation(location, reason: "По расписанию")
        } else if movedDistance >= settings.minDistanceMeters && timeElapsed >= 30 {
            uploadLocation(location, reason: "Перемещение (\(Int(movedDistance)) м)")
        } else if now.timeIntervalSince(lastPollDate) >= 20 {
            lastPollDate = now
            checkBotCommands(using: location)
        }
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        DispatchQueue.main.async {
            self.appendLog("Ошибка GPS: \(error.localizedDescription)", isError: true)
        }
    }

    // MARK: - Private helpers

    private func checkBotCommands(using location: CLLocation) {
        guard let settings = settings else { return }
        let token = settings.botToken
        let chatId = settings.chatId
        let currentOffset = lastUpdateId

        Task {
            let result = await TelegramService.shared.pollForLocationCommand(
                token: token,
                chatId: chatId,
                lastUpdateId: currentOffset
            )
            await MainActor.run {
                self.lastUpdateId = result.newLastUpdateId
            }
            if result.shouldSend {
                await MainActor.run {
                    self.uploadLocation(location, reason: "По команде из Telegram")
                }
            }
        }
    }

    private func uploadLocation(_ location: CLLocation, reason: String) {
        guard let settings = settings else { return }
        let token = settings.botToken
        let chatId = settings.chatId
        let deviceName = settings.deviceName
        let sendDetails = settings.sendDetailsText

        var bgTask: UIBackgroundTaskIdentifier = .invalid
        bgTask = UIApplication.shared.beginBackgroundTask(withName: "GeoPingUpload") {
            UIApplication.shared.endBackgroundTask(bgTask)
            bgTask = .invalid
        }

        DispatchQueue.main.async {
            self.isSending = true
        }

        Task {
            defer {
                DispatchQueue.main.async {
                    self.isSending = false
                }
                if bgTask != .invalid {
                    UIApplication.shared.endBackgroundTask(bgTask)
                    bgTask = .invalid
                }
            }

            do {
                try await TelegramService.shared.sendLocation(
                    token: token,
                    chatId: chatId,
                    latitude: location.coordinate.latitude,
                    longitude: location.coordinate.longitude,
                    horizontalAccuracy: location.horizontalAccuracy
                )

                if sendDetails {
                    let detailsText = await MainActor.run {
                        self.formatDetailsMessage(
                            location: location,
                            deviceName: deviceName,
                            reason: reason
                        )
                    }
                    try await TelegramService.shared.sendMessage(
                        token: token,
                        chatId: chatId,
                        htmlText: detailsText
                    )
                }

                await MainActor.run {
                    self.lastSentDate = Date()
                    self.lastSentLocation = location
                    let lat = String(format: "%.5f", location.coordinate.latitude)
                    let lon = String(format: "%.5f", location.coordinate.longitude)
                    self.appendLog("Отправлено (\(reason)): \(lat), \(lon)", isError: false)
                }
            } catch {
                await MainActor.run {
                    self.appendLog("Ошибка отправки: \(error.localizedDescription)", isError: true)
                }
            }
        }
    }

    private func formatDetailsMessage(location: CLLocation, deviceName: String, reason: String) -> String {
        let lat = String(format: "%.6f", location.coordinate.latitude)
        let lon = String(format: "%.6f", location.coordinate.longitude)
        let acc = Int(location.horizontalAccuracy.rounded())

        let formatter = DateFormatter()
        formatter.dateFormat = "dd.MM.yyyy HH:mm:ss"
        let timeStr = formatter.string(from: location.timestamp)

        let escapedName = TelegramService.escapeHTML(deviceName)
        let escapedReason = TelegramService.escapeHTML(reason)

        var lines: [String] = [
            "📍 <b>\(escapedName)</b> (\(escapedReason))",
            "🧭 Координаты: <code>\(lat), \(lon)</code> (±\(acc) м)",
            "🔋 Заряд: \(batterySummary())",
            "🕒 Время: \(timeStr)"
        ]

        if location.speed >= 0.5 {
            let kmh = Int((location.speed * 3.6).rounded())
            lines.append("🚗 Скорость: ~\(kmh) км/ч")
        }

        let googleURL = "https://maps.google.com/?q=\(lat),\(lon)"
        let appleURL = "https://maps.apple.com/?ll=\(lat),\(lon)&q=\(lat),\(lon)"
        lines.append("🗺 <a href=\"\(googleURL)\">Google Maps</a> · <a href=\"\(appleURL)\">Apple Maps</a>")

        return lines.joined(separator: "\n")
    }

    private func batterySummary() -> String {
        UIDevice.current.isBatteryMonitoringEnabled = true
        let level = UIDevice.current.batteryLevel
        let pct = level >= 0 ? "\(Int((level * 100).rounded()))%" : "н/д"
        switch UIDevice.current.batteryState {
        case .charging:
            return "\(pct) ⚡️ заряжается"
        case .full:
            return "\(pct) 🔌 100%"
        default:
            return pct
        }
    }

    private func appendLog(_ message: String, isError: Bool) {
        let entry = TrackingLogEntry(date: Date(), message: message, isError: isError)
        logs.insert(entry, at: 0)
        if logs.count > 30 {
            logs.removeLast(logs.count - 30)
        }
    }
}
