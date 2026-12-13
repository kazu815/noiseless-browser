import Foundation
import Security

enum KeychainStore {
    private static let service = "com.noiseless.browser"

    static func save(key: String, value: String) {
        let data = Data(value.utf8)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
        ]
        SecItemDelete(query as CFDictionary)
        var add = query
        add[kSecValueData as String] = data
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(add as CFDictionary, nil)
    }

    static func load(key: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func delete(key: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
        ]
        SecItemDelete(query as CFDictionary)
    }
}

enum DeepLError: LocalizedError {
    case noKey
    case http(Int, String)
    case badResponse

    var errorDescription: String? {
        switch self {
        case .noKey:
            return "DeepL APIキーが未設定です。設定画面で自分のキーを入力してください。"
        case .http(let code, let body):
            if code == 403 { return "DeepL APIキーが無効です（403）。" }
            if code == 456 { return "DeepLの無料枠（文字数）を使い切りました（456）。" }
            if code == 429 { return "DeepLへのリクエストが多すぎます。少し待ってください（429）。" }
            return "DeepLエラー \(code): \(body.prefix(120))"
        case .badResponse:
            return "DeepLの応答を読み取れませんでした。"
        }
    }
}

/// DeepL translation client. The API key is the user's own, entered in
/// settings and stored in the Keychain. No key is bundled with the app.
final class DeepLClient {
    static let shared = DeepLClient()
    private var cache: [String: String] = [:]
    private let cacheQueue = DispatchQueue(label: "noiseless.deepl.cache")

    var apiKey: String? {
        KeychainStore.load(key: "deepl_api_key")
    }

    func translate(texts: [String], targetLang: String) async throws -> [String] {
        guard let key = apiKey, !key.isEmpty else { throw DeepLError.noKey }

        // Serve from cache where possible to save quota.
        var results = [String?](repeating: nil, count: texts.count)
        var missing: [(Int, String)] = []
        cacheQueue.sync {
            for (i, text) in texts.enumerated() {
                if let hit = cache[targetLang + "\u{1}" + text] {
                    results[i] = hit
                } else {
                    missing.append((i, text))
                }
            }
        }
        if missing.isEmpty {
            return results.map { $0 ?? "" }
        }

        let host = key.hasSuffix(":fx") ? "api-free.deepl.com" : "api.deepl.com"
        guard let url = URL(string: "https://\(host)/v2/translate") else {
            throw DeepLError.badResponse
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("DeepL-Auth-Key \(key)", forHTTPHeaderField: "Authorization")
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")

        // DeepL accepts up to 50 texts per request; chunk accordingly.
        var offset = 0
        while offset < missing.count {
            let chunk = Array(missing[offset..<min(offset + 50, missing.count)])
            var components: [String] = []
            for (_, text) in chunk {
                components.append("text=" + Self.formEncode(text))
            }
            components.append("target_lang=" + Self.formEncode(targetLang))
            request.httpBody = components.joined(separator: "&").data(using: .utf8)

            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                throw DeepLError.badResponse
            }
            guard http.statusCode == 200 else {
                throw DeepLError.http(http.statusCode,
                                      String(data: data, encoding: .utf8) ?? "")
            }
            struct Payload: Decodable {
                struct Item: Decodable { let text: String }
                let translations: [Item]
            }
            guard let payload = try? JSONDecoder().decode(Payload.self, from: data),
                  payload.translations.count == chunk.count else {
                throw DeepLError.badResponse
            }
            cacheQueue.sync {
                for (j, item) in payload.translations.enumerated() {
                    let (index, source) = chunk[j]
                    results[index] = item.text
                    cache[targetLang + "\u{1}" + source] = item.text
                }
            }
            offset += chunk.count
        }
        return results.map { $0 ?? "" }
    }

    private static func formEncode(_ value: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
    }
}
