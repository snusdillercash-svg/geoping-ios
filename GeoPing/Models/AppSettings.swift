import Foundation
import UIKit

final class AppSettings: ObservableObject {
    private enum Keys {
        static let botToken = "geoping.botToken"
        static let chatId = "geoping.chatId"
        static let deviceName = "geoping.deviceName"
        static let intervalMinutes = "geoping.intervalMinutes"
        static let minDistanceMeters = "geoping.minDistanceMeters"
        static let highAccuracy = "geoping.highAccuracy"
        static let sendDetailsText = "geoping.sendDetailsText"
        static let trackingEnabled = "geoping.trackingEnabled"
    }

    @Published var botToken: String {
        didSet { UserDefaults.standard.set(botToken.trimmingCharacters(in: .whitespacesAndNewlines), forKey: Keys.botToken) }
    }

    @Published var chatId: String {
        didSet { UserDefaults.standard.set(chatId.trimmingCharacters(in: .whitespacesAndNewlines), forKey: Keys.chatId) }
    }

    @Published var deviceName: String {
        didSet { UserDefaults.standard.set(deviceName, forKey: Keys.deviceName) }
    }

    @Published var intervalMinutes: Int {
        didSet { UserDefaults.standard.set(intervalMinutes, forKey: Keys.intervalMinutes) }
    }

    @Published var minDistanceMeters: Double {
        didSet { UserDefaults.standard.set(minDistanceMeters, forKey: Keys.minDistanceMeters) }
    }

    @Published var highAccuracy: Bool {
        didSet { UserDefaults.standard.set(highAccuracy, forKey: Keys.highAccuracy) }
    }

    @Published var sendDetailsText: Bool {
        didSet { UserDefaults.standard.set(sendDetailsText, forKey: Keys.sendDetailsText) }
    }

    @Published var trackingEnabled: Bool {
        didSet { UserDefaults.standard.set(trackingEnabled, forKey: Keys.trackingEnabled) }
    }

    var isConfigured: Bool {
        !botToken.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        !chatId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    init() {
        let defaults = UserDefaults.standard
        self.botToken = defaults.string(forKey: Keys.botToken) ?? ""
        self.chatId = defaults.string(forKey: Keys.chatId) ?? ""
        self.deviceName = defaults.string(forKey: Keys.deviceName) ?? UIDevice.current.name

        let savedInterval = defaults.integer(forKey: Keys.intervalMinutes)
        self.intervalMinutes = savedInterval > 0 ? savedInterval : 5

        let savedDistance = defaults.double(forKey: Keys.minDistanceMeters)
        self.minDistanceMeters = savedDistance > 0 ? savedDistance : 50

        if defaults.object(forKey: Keys.highAccuracy) != nil {
            self.highAccuracy = defaults.bool(forKey: Keys.highAccuracy)
        } else {
            self.highAccuracy = true
        }

        if defaults.object(forKey: Keys.sendDetailsText) != nil {
            self.sendDetailsText = defaults.bool(forKey: Keys.sendDetailsText)
        } else {
            self.sendDetailsText = true
        }

        self.trackingEnabled = defaults.bool(forKey: Keys.trackingEnabled)
    }
}
