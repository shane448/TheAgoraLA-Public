import DeviceCheck
import Foundation
import Security

extension Notification.Name {
    static let agoraFreeCreditsUsedUp = Notification.Name("TheAgoraLA.AgoraFreeCreditsUsedUp")
}

/// Free AI credits that The Agora provides to new listeners.
///
/// The Agora's free-credits service (see `FreeCredits/`) issues each install one
/// OpenRouter key with a spending cap. The app uses that key exactly like a
/// listener's own key. When the cap is spent, OpenRouter refuses the key and the
/// listener is asked to connect their own AI account. No Agora-owned key is ever
/// stored in the app.
enum AgoraFreeCredits {
    struct Grant {
        let key: String
        let allowanceUSD: Double
        let remainingUSD: Double
    }

    enum ClaimError: LocalizedError {
        case notOffered
        case ended(code: String, message: String)
        case unavailable(String)

        var errorDescription: String? {
            switch self {
            case .notOffered:
                return "Free AI credits are not available in this version. Connect your own AI to continue."
            case .ended(_, let message), .unavailable(let message):
                return message
            }
        }

        /// True when this install or device can never receive free credits again.
        var permanentlyEndsFreeCredits: Bool {
            if case .ended(let code, _) = self {
                return code == "free_credits_used" || code == "device_already_claimed" || code == "device_check_required"
            }
            return false
        }
    }

    static let usedUpMessage = "You've used the free AI credits provided by The Agora LA. To keep using the app, please connect your own AI."
    private static let temporaryMessage = "Free AI credits could not be started right now. Please try again in a few minutes, or connect your own AI."
    private static let endedCodes: Set<String> = [
        "free_credits_used", "device_already_claimed", "device_check_required", "program_exhausted",
    ]
    private static let keychainService = "com.theagora.la.personal-ai"
    private static let installAccount = "agora-install-id"

    static var serviceURL: URL? {
        guard let value = Bundle.main.object(forInfoDictionaryKey: "AgoraFreeCreditsURL") as? String else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.contains("$("),
              let url = URL(string: trimmed), url.scheme == "https", url.host != nil else { return nil }
        return url
    }

    static var isOffered: Bool { serviceURL != nil }

    static func claim() async throws -> Grant {
        guard let base = serviceURL else { throw ClaimError.notOffered }
        var body: [String: Any] = ["installID": installID(), "platform": "ios"]
        if let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String {
            body["appVersion"] = version
        }
        if DCDevice.current.isSupported, let token = try? await DCDevice.current.generateToken() {
            body["deviceToken"] = token.base64EncodedString()
            #if DEBUG
            body["deviceCheckEnvironment"] = "development"
            #endif
        }

        var request = URLRequest(url: base.appendingPathComponent("v1/claim"))
        request.httpMethod = "POST"
        request.timeoutInterval = 30
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await URLSession.shared.data(for: request)
        } catch {
            throw ClaimError.unavailable(temporaryMessage)
        }
        guard let http = response as? HTTPURLResponse else { throw ClaimError.unavailable(temporaryMessage) }
        let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        let message = (object?["message"] as? String) ?? temporaryMessage

        if (200...299).contains(http.statusCode) {
            guard let key = object?["key"] as? String, key.hasPrefix("sk-or-") else {
                throw ClaimError.unavailable(temporaryMessage)
            }
            let allowance = (object?["allowanceUSD"] as? NSNumber)?.doubleValue ?? 0
            let remaining = (object?["remainingUSD"] as? NSNumber)?.doubleValue ?? allowance
            return Grant(key: key, allowanceUSD: allowance, remainingUSD: remaining)
        }
        if let code = object?["code"] as? String, endedCodes.contains(code) {
            throw ClaimError.ended(code: code, message: message)
        }
        throw ClaimError.unavailable(message)
    }

    /// Whether OpenRouter refused a request because the free-credit key or The Agora's
    /// balance is spent. A momentary in-flight budget refusal is not treated as spent.
    static func isSpentResponse(statusCode: Int, data: Data) -> Bool {
        let error = ((try? JSONSerialization.jsonObject(with: data)) as? [String: Any])?["error"] as? [String: Any]
        let metadata = error?["metadata"] as? [String: Any]
        switch statusCode {
        case 402:
            return (metadata?["reason"] as? String) != "in_flight_budget_exhausted"
        case 403:
            return (metadata?["limit_source"] as? String) == "openrouter_key_limit"
        default:
            return false
        }
    }

    /// Formatters are costly to create, so this one is shared.
    private static let currencyFormatter: NumberFormatter = {
        let formatter = NumberFormatter()
        formatter.numberStyle = .currency
        formatter.currencyCode = "USD"
        formatter.locale = Locale(identifier: "en_US")
        return formatter
    }()

    static func formatted(_ amount: Double) -> String {
        currencyFormatter.string(from: NSNumber(value: max(0, amount))) ?? String(format: "$%.2f", max(0, amount))
    }

    /// A random identifier for this install, kept in the Keychain so it survives reinstalls.
    /// It identifies nothing about the listener and is used only to issue free credits once.
    static func installID() -> String {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: installAccount,
            kSecMatchLimit as String: kSecMatchLimitOne,
            kSecReturnData as String: true,
        ]
        var item: CFTypeRef?
        if SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
           let data = item as? Data,
           let value = String(data: data, encoding: .utf8),
           UUID(uuidString: value) != nil {
            return value
        }
        let value = UUID().uuidString.lowercased()
        let identity: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: installAccount,
        ]
        let attributes: [String: Any] = [
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
            kSecValueData as String: Data(value.utf8),
        ]
        // Replaces an unreadable value in place instead of failing as a duplicate.
        if SecItemUpdate(identity as CFDictionary, attributes as CFDictionary) == errSecItemNotFound {
            var item = identity
            item.merge(attributes) { _, new in new }
            SecItemAdd(item as CFDictionary, nil)
        }
        return value
    }
}
