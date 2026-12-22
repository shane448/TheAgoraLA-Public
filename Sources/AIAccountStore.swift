import AuthenticationServices
import CryptoKit
import Foundation
import Security
import UIKit

/// OpenRouter's "latest" names always point at the newest version in a model family, so
/// listeners get newer AI without an app update. They never move to another family.
enum AIModel {
    static let strongest = "~openai/gpt-astra-latest"
    /// One step down, at about a quarter of the cost.
    static let strong = "~openai/gpt-sol-latest"
    static let balanced = "~openai/gpt-terra-latest"
    /// Quick and inexpensive: scans transcript sections and grades answers.
    static let small = "~openai/gpt-luna-latest"

    /// The next less costly AI, for finishing an episode on the last of the free credits.
    static func lighter(than model: String) -> String? {
        let strongestFirst = [strongest, strong, balanced, small]
        guard let index = strongestFirst.firstIndex(of: model), index + 1 < strongestFirst.count else { return nil }
        return strongestFirst[index + 1]
    }
}

/// The AI that chooses the key ideas and writes the questions.
enum AIPowerLevel: String, CaseIterable, Identifiable {
    case maximum
    case high
    case balanced
    case economical
    case free

    /// Used with the listener's own account until they pick a level in AI Setup.
    static let recommended = AIPowerLevel.maximum

    /// The level a request runs at. The Agora pays for free credits, so those use the
    /// strong AI instead of the strongest: one long episode on the strongest AI can
    /// need more than a listener's whole allowance.
    static func inUse(saved: String?, onFreeCredits: Bool) -> AIPowerLevel {
        let chosen = AIPowerLevel(rawValue: saved ?? "") ?? recommended
        return onFreeCredits && chosen == .maximum ? .high : chosen
    }

    var id: String { rawValue }

    var title: String {
        switch self {
        case .high: return "High quality"
        case .balanced: return "Balanced"
        case .economical: return "Economical"
        case .maximum: return "Maximum quality"
        case .free: return "Free model"
        }
    }

    var detail: String {
        switch self {
        case .high: return "A strong AI, at about a quarter of the cost of Maximum"
        case .balanced: return "Good analysis with moderate cost"
        case .economical: return "Fastest and lowest-cost option"
        case .maximum: return "The newest, strongest AI, at a higher cost"
        case .free: return "Open model at no charge. Scanning and grading still cost a few cents, and free capacity is rate limited."
        }
    }

    var modelID: String {
        switch self {
        case .high: return AIModel.strong
        case .balanced: return AIModel.balanced
        case .economical: return AIModel.small
        case .maximum: return AIModel.strongest
        case .free: return "nvidia/nemotron-3-super-120b-a12b:free"
        }
    }
}

enum AIAccountError: LocalizedError {
    case couldNotStartSignIn
    case invalidCallback
    case invalidAPIKey
    case managementAPIKey
    case signInRejected(String)
    case keychainFailure
    case secureRandomUnavailable
    case dataSharingPermissionRequired

    var errorDescription: String? {
        switch self {
        case .dataSharingPermissionRequired:
            return "Permission is needed before sending podcast material or your answers to AI providers. Choose Allow AI & Analyze to continue."
        case .couldNotStartSignIn:
            return "The AI sign-in window could not be opened."
        case .secureRandomUnavailable:
            return "The AI sign-in could not be started securely on this device. Please try again."
        case .invalidCallback:
            return "The AI sign-in did not return a valid authorization."
        case .invalidAPIKey:
            return "That key could not be verified. Paste the complete OpenRouter API key beginning with sk-or-, then try again."
        case .managementAPIKey:
            return "That is a management key, which cannot run AI requests. Create and paste a regular OpenRouter API key instead."
        case .signInRejected(let message):
            return message
        case .keychainFailure:
            return "The secure AI connection could not be saved on this device."
        }
    }
}

@MainActor
final class AIAccountStore: NSObject, ObservableObject {
    @Published private(set) var isConnected: Bool
    @Published var allowsAIProcessing: Bool {
        didSet { AIProcessingConsent.setAllowed(allowsAIProcessing) }
    }
    @Published var powerLevel: AIPowerLevel {
        didSet { UserDefaults.standard.set(powerLevel.rawValue, forKey: Self.powerLevelKey) }
    }
    /// True while the saved key is a free-credit key issued by The Agora.
    @Published private(set) var isUsingFreeCredits: Bool
    @Published private(set) var freeCreditsRemainingUSD: Double?
    @Published private(set) var freeCreditsAllowanceUSD: Double?
    @Published private(set) var freeCreditsUsedUp: Bool
    /// Why free credits could not start, shown in AI Setup.
    @Published private(set) var freeCreditsMessage: String?
    /// Set when free credits run out, so the app can tell the listener once.
    @Published var freeCreditsNoticePending = false

    nonisolated private static let powerLevelKey = "TheAgoraLA.AI.PowerLevel"
    nonisolated private static let freeAllowanceKey = "TheAgoraLA.FreeCredits.AllowanceUSD"
    /// Version 2: earlier versions could set this while credits were left, because one
    /// request was too large. A fresh key lets the server decide again.
    nonisolated private static let freeUsedUpKey = "TheAgoraLA.FreeCredits.UsedUp.v2"
    nonisolated private static let keychainService = "com.theagora.la.personal-ai"
    nonisolated private static let keychainAccount = "openrouter-oauth-key"
    nonisolated private static let keySourceAccount = "openrouter-key-source"
    nonisolated private static let freeCreditsSource = "agora-free-credits"
    private var webSession: ASWebAuthenticationSession?

    override init() {
        let saved = UserDefaults.standard.string(forKey: Self.powerLevelKey)
        powerLevel = AIPowerLevel(rawValue: saved ?? "") ?? .recommended
        allowsAIProcessing = Self.hasDataSharingConsent
        let hasKey = Self.readAPIKey() != nil
        isConnected = hasKey
        isUsingFreeCredits = hasKey && Self.usesFreeCredits()
        let allowance = UserDefaults.standard.double(forKey: Self.freeAllowanceKey)
        freeCreditsAllowanceUSD = allowance > 0 ? allowance : nil
        freeCreditsUsedUp = UserDefaults.standard.bool(forKey: Self.freeUsedUpKey)
        super.init()
        Self.migrateKeychainAccessibility()
    }

    /// New listeners can start with The Agora's free credits, with no account or setup.
    var canStartFreeCredits: Bool {
        AgoraFreeCredits.isOffered && !isConnected && !freeCreditsUsedUp
    }

    func startFreeCredits() async throws {
        guard allowsAIProcessing else { throw AIAccountError.dataSharingPermissionRequired }
        do {
            let grant = try await AgoraFreeCredits.claim()
            guard Self.saveAPIKey(grant.key, isFreeCredits: true) else { throw AIAccountError.keychainFailure }
            if grant.allowanceUSD > 0 {
                freeCreditsAllowanceUSD = grant.allowanceUSD
                UserDefaults.standard.set(grant.allowanceUSD, forKey: Self.freeAllowanceKey)
            }
            freeCreditsRemainingUSD = grant.remainingUSD
            freeCreditsMessage = nil
            isUsingFreeCredits = true
            isConnected = true
        } catch let error as AgoraFreeCredits.ClaimError {
            freeCreditsMessage = error.localizedDescription
            if error.permanentlyEndsFreeCredits { setFreeCreditsUsedUp(true) }
            throw error
        }
    }

    /// Called when OpenRouter refuses the free-credit key because its allowance is spent.
    func markFreeCreditsUsedUp() {
        guard isUsingFreeCredits else { return }
        Self.deleteAPIKey()
        isConnected = false
        isUsingFreeCredits = false
        freeCreditsRemainingUSD = 0
        freeCreditsMessage = AgoraFreeCredits.usedUpMessage
        setFreeCreditsUsedUp(true)
        freeCreditsNoticePending = true
    }

    private func setFreeCreditsUsedUp(_ value: Bool) {
        freeCreditsUsedUp = value
        UserDefaults.standard.set(value, forKey: Self.freeUsedUpKey)
    }

    private func didConnectPersonalAccount() {
        isConnected = true
        isUsingFreeCredits = false
        freeCreditsNoticePending = false
        freeCreditsMessage = nil
    }

    func connect() async throws {
        guard allowsAIProcessing else { throw AIAccountError.dataSharingPermissionRequired }
        let verifier = try Self.randomVerifier()
        let challenge = Self.codeChallenge(for: verifier)
        var components = URLComponents(string: "https://openrouter.ai/auth")
        components?.queryItems = [
            URLQueryItem(name: "callback_url", value: AppLinks.openRouterCallback.absoluteString),
            URLQueryItem(name: "code_challenge", value: challenge),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
        ]
        guard let authorizationURL = components?.url else { throw AIAccountError.couldNotStartSignIn }

        let callbackURL = try await beginWebAuthentication(at: authorizationURL)
        guard let callbackComponents = URLComponents(url: callbackURL, resolvingAgainstBaseURL: false),
              let code = callbackComponents.queryItems?.first(where: { $0.name == "code" })?.value,
              !code.isEmpty else {
            throw AIAccountError.invalidCallback
        }

        let key = try await exchange(code: code, verifier: verifier)
        guard Self.saveAPIKey(key, isFreeCredits: false) else { throw AIAccountError.keychainFailure }
        didConnectPersonalAccount()
    }

    func connect(usingAPIKey rawKey: String) async throws {
        guard allowsAIProcessing else { throw AIAccountError.dataSharingPermissionRequired }
        let key = rawKey
            .components(separatedBy: .whitespacesAndNewlines)
            .joined()
            .trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
        guard key.hasPrefix("sk-or-"), key.count >= 20, key.count <= 500 else {
            throw AIAccountError.invalidAPIKey
        }

        guard let url = URL(string: "https://openrouter.ai/api/v1/key") else {
            throw AIAccountError.invalidAPIKey
        }
        var request = URLRequest(url: url)
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        request.timeoutInterval = 30

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw AIAccountError.invalidAPIKey
        }
        guard (200...299).contains(http.statusCode) else {
            if http.statusCode == 401 || http.statusCode == 403 {
                throw AIAccountError.invalidAPIKey
            }
            let message = Self.serviceMessage(from: data) ?? "OpenRouter could not verify the key right now. Please try again."
            throw AIAccountError.signInRejected(message)
        }
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let details = object["data"] as? [String: Any] else {
            throw AIAccountError.invalidAPIKey
        }
        if details["is_management_key"] as? Bool == true {
            throw AIAccountError.managementAPIKey
        }
        guard Self.saveAPIKey(key, isFreeCredits: false) else { throw AIAccountError.keychainFailure }
        didConnectPersonalAccount()
    }

    func disconnect() {
        Self.deleteAPIKey()
        isConnected = false
        isUsingFreeCredits = false
        allowsAIProcessing = false
    }

    func refreshConnectionStatus() async {
        guard let key = Self.readAPIKey(), !key.isEmpty else {
            isConnected = false
            return
        }
        guard let url = URL(string: "https://openrouter.ai/api/v1/key") else { return }
        var request = URLRequest(url: url)
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        request.timeoutInterval = 15

        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse else { return }
            if (200...299).contains(http.statusCode) {
                isConnected = true
                guard isUsingFreeCredits else { return }
                let details = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["data"] as? [String: Any]
                if let remaining = (details?["limit_remaining"] as? NSNumber)?.doubleValue {
                    freeCreditsRemainingUSD = remaining
                    let allowance = UserDefaults.standard.double(forKey: Self.freeAllowanceKey)
                    if allowance > 0 { freeCreditsAllowanceUSD = allowance }
                    if remaining < AgoraFreeCredits.spentBelowUSD { await renewOrEndFreeCredits(replacing: key) }
                }
            } else if isUsingFreeCredits, AgoraFreeCredits.isCreditRefusal(statusCode: http.statusCode, data: data) {
                await renewOrEndFreeCredits(replacing: key)
            } else if http.statusCode == 401, isUsingFreeCredits {
                switch await Self.reissueFreeCreditsKey(replacing: key) {
                case .replaced: isConnected = true
                case .ended: markFreeCreditsUsedUp()
                case .unavailable: break
                }
            } else if http.statusCode == 401 {
                invalidateConnection()
            }
        } catch {
            // A temporary network failure does not mean the saved account was disconnected.
        }
    }

    /// The saved key is spent. The Agora may have raised the allowance since it was
    /// issued, so its server has the last word.
    private func renewOrEndFreeCredits(replacing key: String) async {
        if case .replaced = await Self.reissueFreeCreditsKey(replacing: key) {
            isConnected = true
            freeCreditsRemainingUSD = nil
        } else {
            markFreeCreditsUsedUp()
        }
    }

    func invalidateConnection() {
        Self.deleteAPIKey()
        isConnected = false
        isUsingFreeCredits = false
    }

    /// Handles `.aiConnectionInvalidated`. The key is removed only if it is still the
    /// one that was rejected, so a late failure can't disconnect a newly saved key.
    func invalidateConnection(matching notification: Notification) {
        if let rejected = notification.userInfo?[Self.keyFingerprintUserInfoKey] as? String,
           let current = Self.readAPIKey(),
           Self.keyFingerprint(current) != rejected {
            return
        }
        invalidateConnection()
    }

    nonisolated static let keyFingerprintUserInfoKey = "TheAgoraLA.KeyFingerprint"

    /// A short, non-reversible identifier for comparing keys without exposing them.
    nonisolated static func keyFingerprint(_ key: String) -> String {
        SHA256.hash(data: Data(key.utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
    }

    enum FreeCreditsReissueOutcome: Sendable {
        case replaced(String)
        case ended
        case unavailable
    }

    /// Asks The Agora's service for a fresh free-credit key carrying the remaining
    /// balance, after OpenRouter rejected the saved one. Concurrent requests share one
    /// reissue, and a key that was already replaced is simply returned.
    nonisolated static func reissueFreeCreditsKey(replacing staleKey: String) async -> FreeCreditsReissueOutcome {
        await FreeCreditsReissuer.shared.reissue(replacing: staleKey)
    }

    fileprivate nonisolated static func performFreeCreditsReissue() async -> FreeCreditsReissueOutcome {
        guard AgoraFreeCredits.isOffered else { return .unavailable }
        do {
            let grant = try await AgoraFreeCredits.claim()
            guard saveAPIKey(grant.key, isFreeCredits: true) else { return .unavailable }
            if grant.allowanceUSD > 0 { UserDefaults.standard.set(grant.allowanceUSD, forKey: freeAllowanceKey) }
            return .replaced(grant.key)
        } catch let error as AgoraFreeCredits.ClaimError where error.permanentlyEndsFreeCredits {
            return .ended
        } catch {
            return .unavailable
        }
    }

    nonisolated static func apiKey() -> String? {
        readAPIKey()
    }

    /// Whether the saved key is a free-credit key from The Agora rather than the listener's own.
    nonisolated static func usesFreeCredits() -> Bool {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: keySourceAccount,
            kSecMatchLimit as String: kSecMatchLimitOne,
            kSecReturnData as String: true,
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data else { return false }
        return String(data: data, encoding: .utf8) == freeCreditsSource
    }

    nonisolated static var hasDataSharingConsent: Bool {
        AIProcessingConsent.isAllowed()
    }

    private nonisolated static func migrateKeychainAccessibility() {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: keychainAccount,
        ]
        SecItemUpdate(query as CFDictionary, [
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ] as CFDictionary)
    }

    nonisolated static func selectedModelID() -> String {
        let saved = UserDefaults.standard.string(forKey: powerLevelKey)
        return AIPowerLevel.inUse(saved: saved, onFreeCredits: usesFreeCredits()).modelID
    }

    private func beginWebAuthentication(at url: URL) async throws -> URL {
        try await withCheckedThrowingContinuation { continuation in
            let session = ASWebAuthenticationSession(url: url, callbackURLScheme: "theagorala") { [weak self] url, error in
                self?.webSession = nil
                if let error {
                    continuation.resume(throwing: error)
                } else if let url {
                    continuation.resume(returning: url)
                } else {
                    continuation.resume(throwing: AIAccountError.invalidCallback)
                }
            }
            session.presentationContextProvider = self
            session.prefersEphemeralWebBrowserSession = false
            webSession = session
            guard session.start() else {
                webSession = nil
                continuation.resume(throwing: AIAccountError.couldNotStartSignIn)
                return
            }
        }
    }

    private func exchange(code: String, verifier: String) async throws -> String {
        guard let url = URL(string: "https://openrouter.ai/api/v1/auth/keys") else {
            throw AIAccountError.invalidCallback
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.timeoutInterval = 30
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "code": code,
            "code_verifier": verifier,
            "code_challenge_method": "S256",
        ])

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            let message = Self.serviceMessage(from: data) ?? "The AI account did not approve this connection."
            throw AIAccountError.signInRejected(message)
        }
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let key = object["key"] as? String,
              !key.isEmpty else {
            throw AIAccountError.invalidCallback
        }
        return key
    }

    private nonisolated static func randomVerifier() throws -> String {
        var bytes = [UInt8](repeating: 0, count: 48)
        guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else {
            throw AIAccountError.secureRandomUnavailable
        }
        return Data(bytes).base64URLEncodedString()
    }

    private nonisolated static func codeChallenge(for verifier: String) -> String {
        Data(SHA256.hash(data: Data(verifier.utf8))).base64URLEncodedString()
    }

    /// Replaces the saved key in place, so a failed write never leaves the listener
    /// disconnected from the key that was working.
    fileprivate nonisolated static func saveAPIKey(_ key: String, isFreeCredits: Bool) -> Bool {
        guard upsertKeychainItem(account: keychainAccount, value: Data(key.utf8)) else { return false }
        if isFreeCredits {
            guard upsertKeychainItem(account: keySourceAccount, value: Data(freeCreditsSource.utf8)) else {
                deleteAPIKey()
                return false
            }
        } else {
            SecItemDelete([
                kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: keychainService,
                kSecAttrAccount as String: keySourceAccount,
            ] as CFDictionary)
        }
        return true
    }

    private nonisolated static func upsertKeychainItem(account: String, value: Data) -> Bool {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: account,
        ]
        let attributes: [String: Any] = [
            kSecValueData as String: value,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]
        let status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if status == errSecSuccess { return true }
        guard status == errSecItemNotFound else { return false }
        var item = query
        item.merge(attributes) { _, new in new }
        return SecItemAdd(item as CFDictionary, nil) == errSecSuccess
    }

    private nonisolated static func readAPIKey() -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: keychainAccount,
            kSecMatchLimit as String: kSecMatchLimitOne,
            kSecReturnData as String: true,
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    private nonisolated static func deleteAPIKey() {
        for account in [keychainAccount, keySourceAccount] {
            let query: [String: Any] = [
                kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: keychainService,
                kSecAttrAccount as String: account,
            ]
            SecItemDelete(query as CFDictionary)
        }
    }

    private nonisolated static func serviceMessage(from data: Data) -> String? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        if let error = object["error"] as? [String: Any] { return error["message"] as? String }
        return object["message"] as? String
    }
}

extension AIAccountStore: ASWebAuthenticationPresentationContextProviding {
    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        return scenes.flatMap(\.windows).first(where: \.isKeyWindow) ?? ASPresentationAnchor()
    }
}

private extension Data {
    func base64URLEncodedString() -> String {
        base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}

/// Lets concurrent requests that hit the same rejected free-credit key share one reissue.
private actor FreeCreditsReissuer {
    static let shared = FreeCreditsReissuer()
    private var inFlight: Task<AIAccountStore.FreeCreditsReissueOutcome, Never>?

    func reissue(replacing staleKey: String) async -> AIAccountStore.FreeCreditsReissueOutcome {
        if let current = AIAccountStore.apiKey(), current != staleKey, AIAccountStore.usesFreeCredits() {
            return .replaced(current)
        }
        if let inFlight { return await inFlight.value }
        let task = Task { await AIAccountStore.performFreeCreditsReissue() }
        inFlight = task
        let outcome = await task.value
        inFlight = nil
        return outcome
    }
}
