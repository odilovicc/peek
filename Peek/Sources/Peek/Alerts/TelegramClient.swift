// Minimal Telegram Bot API client — plain HTTPS requests from this Mac, no server of our own.
// The token is part of the URL, so errors are rewritten before anyone can log them.

import Foundation

struct TelegramClient: Sendable {
    let token: String

    struct Failure: LocalizedError {
        let errorDescription: String?
        init(_ text: String) { errorDescription = text }
    }

    private struct Response<T: Decodable>: Decodable {
        let ok: Bool
        let result: T?
        let description: String?
    }

    struct Bot: Decodable { let username: String }

    struct Update: Decodable {
        struct Message: Decodable {
            struct Chat: Decodable { let id: Int64; let type: String }
            let chat: Chat
            let text: String?
        }
        let message: Message?
    }

    /// A valid token looks like "123456789:AA…" — checked before it goes into a URL.
    static func isPlausibleToken(_ token: String) -> Bool {
        token.range(of: #"^\d{5,}:[A-Za-z0-9_-]{30,}$"#, options: .regularExpression) != nil
    }

    func getMe() async throws -> Bot { try await call("getMe", as: Bot.self) }

    /// The private chat that sent the pairing code — so a stranger who finds the bot can't subscribe.
    func pairedChat(code: String) async throws -> Int64? {
        Self.chat(in: try await call("getUpdates", as: [Update].self), code: code)
    }

    static func chat(in updates: [Update], code: String) -> Int64? {
        updates.reversed().compactMap(\.message).first { message in
            guard message.chat.type == "private", let text = message.text?.trimmingCharacters(in: .whitespaces) else { return false }
            return text == code || text == "/start \(code)"
        }?.chat.id
    }

    func sendMessage(_ text: String, to chat: Int64) async throws {
        _ = try await call("sendMessage", form: ["chat_id": "\(chat)", "text": text], as: Ignored.self)
    }

    func sendPhoto(_ jpeg: Data, caption: String, to chat: Int64) async throws {
        _ = try await call("sendPhoto", form: ["chat_id": "\(chat)", "caption": caption],
                           file: (name: "photo", filename: "attempt.jpg", data: jpeg), as: Ignored.self)
    }

    private struct Ignored: Decodable {}

    private func call<T: Decodable>(_ method: String, form: [String: String] = [:],
                                    file: (name: String, filename: String, data: Data)? = nil, as _: T.Type) async throws -> T {
        guard Self.isPlausibleToken(token), let url = URL(string: "https://api.telegram.org/bot\(token)/\(method)") else {
            throw Failure("Неверный формат токена")
        }
        var request = URLRequest(url: url, timeoutInterval: 30)
        if !form.isEmpty || file != nil {
            let boundary = "peek-\(UUID().uuidString)"
            request.httpMethod = "POST"
            request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
            request.httpBody = Self.multipart(form, file: file, boundary: boundary)
        }
        let data: Data
        do {
            (data, _) = try await URLSession(configuration: .ephemeral).data(for: request)
        } catch {
            throw Failure("Нет связи с Telegram (\((error as? URLError)?.code.rawValue ?? 0))")
        }
        guard let response = try? JSONDecoder().decode(Response<T>.self, from: data) else { throw Failure("Непонятный ответ Telegram") }
        guard response.ok, let result = response.result else {
            // sendMessage/sendPhoto return objects we ignore; `ok` is what matters.
            throw Failure(response.description ?? "Telegram отклонил запрос")
        }
        return result
    }

    static func multipart(_ form: [String: String], file: (name: String, filename: String, data: Data)?, boundary: String) -> Data {
        var body = Data()
        func add(_ s: String) { body.append(Data(s.utf8)) }
        for (key, value) in form.sorted(by: { $0.key < $1.key }) {
            add("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(key)\"\r\n\r\n\(value)\r\n")
        }
        if let file {
            add("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(file.name)\"; filename=\"\(file.filename)\"\r\n")
            add("Content-Type: image/jpeg\r\n\r\n")
            body.append(file.data)
            add("\r\n")
        }
        add("--\(boundary)--\r\n")
        return body
    }
}
