import Foundation

enum TelegramError: LocalizedError {
    case invalidURL
    case invalidTokenOrChatId
    case httpError(Int, String)
    case apiError(String)
    case noChatsFound

    var errorDescription: String? {
        switch self {
        case .invalidURL:
            return "Некорректный URL Telegram API"
        case .invalidTokenOrChatId:
            return "Укажите Bot Token и Chat ID в настройках"
        case .httpError(let code, let body):
            return "HTTP \(code): \(body)"
        case .apiError(let description):
            return "Telegram API: \(description)"
        case .noChatsFound:
            return "Чаты не найдены. Сначала откройте своего бота в Telegram и отправьте ему /start"
        }
    }
}

struct TelegramDetectedChat {
    let chatId: String
    let label: String
}

private struct TelegramAPIResponse<T: Decodable>: Decodable {
    let ok: Bool
    let result: T?
    let description: String?
}

private struct TelegramEmptyResult: Decodable {}

private struct TelegramUpdate: Decodable {
    let update_id: Int
    let message: TelegramMessage?
    let channel_post: TelegramMessage?
}

private struct TelegramMessage: Decodable {
    let chat: TelegramChat
    let text: String?
}

private struct TelegramChat: Decodable {
    let id: Int64
    let first_name: String?
    let last_name: String?
    let username: String?
    let title: String?

    var displayName: String {
        if let title = title, !title.isEmpty { return title }
        let full = [first_name, last_name].compactMap { $0 }.joined(separator: " ")
        if !full.isEmpty {
            if let username = username, !username.isEmpty {
                return "\(full) (@\(username))"
            }
            return full
        }
        if let username = username, !username.isEmpty { return "@\(username)" }
        return "ID \(id)"
    }
}

final class TelegramService {
    static let shared = TelegramService()
    private let session: URLSession

    private init() {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 20
        config.timeoutIntervalForResource = 30
        self.session = URLSession(configuration: config)
    }

    func sendLocation(
        token: String,
        chatId: String,
        latitude: Double,
        longitude: Double,
        horizontalAccuracy: Double?
    ) async throws {
        let cleanToken = token.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanChatId = chatId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanToken.isEmpty, !cleanChatId.isEmpty else {
            throw TelegramError.invalidTokenOrChatId
        }

        var payload: [String: Any] = [
            "chat_id": cleanChatId,
            "latitude": latitude,
            "longitude": longitude
        ]
        if let acc = horizontalAccuracy, acc > 0, acc <= 1500 {
            payload["horizontal_accuracy"] = acc
        }

        try await postJSON(token: cleanToken, method: "sendLocation", payload: payload)
    }

    func sendMessage(token: String, chatId: String, htmlText: String) async throws {
        let cleanToken = token.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanChatId = chatId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanToken.isEmpty, !cleanChatId.isEmpty else {
            throw TelegramError.invalidTokenOrChatId
        }

        let payload: [String: Any] = [
            "chat_id": cleanChatId,
            "text": htmlText,
            "parse_mode": "HTML",
            "disable_web_page_preview": true
        ]

        try await postJSON(token: cleanToken, method: "sendMessage", payload: payload)
    }

    func detectLatestChatId(token: String) async throws -> TelegramDetectedChat {
        let cleanToken = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanToken.isEmpty else {
            throw TelegramError.invalidTokenOrChatId
        }
        guard let url = URL(string: "https://api.telegram.org/bot\(cleanToken)/getUpdates?limit=25") else {
            throw TelegramError.invalidURL
        }

        let (data, response) = try await session.data(from: url)
        try validateHTTP(response: response, data: data)

        let decoded = try JSONDecoder().decode(TelegramAPIResponse<[TelegramUpdate]>.self, from: data)
        guard decoded.ok, let updates = decoded.result else {
            throw TelegramError.apiError(decoded.description ?? "Неизвестная ошибка")
        }

        for update in updates.reversed() {
            if let chat = update.message?.chat ?? update.channel_post?.chat {
                return TelegramDetectedChat(chatId: String(chat.id), label: chat.displayName)
            }
        }
        throw TelegramError.noChatsFound
    }

    func pollForLocationCommand(
        token: String,
        chatId: String,
        lastUpdateId: Int
    ) async -> (shouldSend: Bool, newLastUpdateId: Int) {
        let cleanToken = token.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanChatId = chatId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanToken.isEmpty, !cleanChatId.isEmpty else {
            return (false, lastUpdateId)
        }

        let offsetParam = lastUpdateId > 0 ? "?offset=\(lastUpdateId + 1)&limit=20" : "?limit=10"
        guard let url = URL(string: "https://api.telegram.org/bot\(cleanToken)/getUpdates\(offsetParam)") else {
            return (false, lastUpdateId)
        }

        do {
            let (data, response) = try await session.data(from: url)
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                return (false, lastUpdateId)
            }
            let decoded = try JSONDecoder().decode(TelegramAPIResponse<[TelegramUpdate]>.self, from: data)
            guard decoded.ok, let updates = decoded.result, !updates.isEmpty else {
                return (false, lastUpdateId)
            }

            var maxId = lastUpdateId
            var triggered = false
            for update in updates {
                if update.update_id > maxId {
                    maxId = update.update_id
                }
                if lastUpdateId == 0 {
                    // On first poll, only advance offset without triggering on old history.
                    continue
                }
                if let msg = update.message,
                   String(msg.chat.id) == cleanChatId,
                   let text = msg.text?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
                    if text.hasPrefix("/loc") || text.hasPrefix("/where") || text.hasPrefix("/ping") || text == "📍" || text == "где" {
                        triggered = true
                    }
                }
            }
            return (triggered, maxId)
        } catch {
            return (false, lastUpdateId)
        }
    }

    static func escapeHTML(_ text: String) -> String {
        text
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
    }

    private func postJSON(token: String, method: String, payload: [String: Any]) async throws {
        guard let url = URL(string: "https://api.telegram.org/bot\(token)/\(method)") else {
            throw TelegramError.invalidURL
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)

        let (data, response) = try await session.data(for: request)
        try validateHTTP(response: response, data: data)

        let decoded = try JSONDecoder().decode(TelegramAPIResponse<TelegramEmptyResult>.self, from: data)
        if !decoded.ok {
            throw TelegramError.apiError(decoded.description ?? "Ошибка Telegram API")
        }
    }

    private func validateHTTP(response: URLResponse, data: Data) throws {
        guard let http = response as? HTTPURLResponse else { return }
        guard (200...299).contains(http.statusCode) else {
            if let decoded = try? JSONDecoder().decode(TelegramAPIResponse<TelegramEmptyResult>.self, from: data),
               let desc = decoded.description {
                throw TelegramError.apiError(desc)
            }
            let body = String(data: data, encoding: .utf8) ?? ""
            throw TelegramError.httpError(http.statusCode, body)
        }
    }
}
