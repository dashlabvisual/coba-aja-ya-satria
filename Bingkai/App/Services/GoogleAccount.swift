import AuthenticationServices
import BingkaiCore
import Combine
import CryptoKit
import Foundation
import UIKit

struct URLSessionTransport: HTTPTransport {
    let session: URLSession

    init(allowsCellular: Bool) {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.allowsCellularAccess = allowsCellular
        configuration.timeoutIntervalForRequest = 60
        configuration.waitsForConnectivity = false
        session = URLSession(configuration: configuration)
    }

    func send(_ request: URLRequest, body: Data?) async throws -> HTTPResult {
        let (data, response): (Data, URLResponse)
        if let body {
            (data, response) = try await session.upload(for: request, from: body)
        } else {
            (data, response) = try await session.data(for: request)
        }
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        var headers: [String: String] = [:]
        for (key, value) in http.allHeaderFields { headers["\(key)"] = "\(value)" }
        return HTTPResult(status: http.statusCode, headers: headers, data: data)
    }
}

/// Menyimpan token dan memperbaruinya. Permintaan yang datang bersamaan berbagi satu refresh.
actor TokenVault: AccessTokenProviding {
    private static let key = "google-tokens"
    private var tokens: OAuthTokens?
    private var auth: GoogleOAuth?
    private var refreshing: Task<OAuthTokens, Error>?
    private let transport = URLSessionTransport(allowsCellular: true)

    init(clientID: String) {
        auth = GoogleOAuth(clientID: clientID)
        tokens = Keychain.read(Self.key).flatMap { try? JSONDecoder().decode(OAuthTokens.self, from: $0) }
    }

    var current: OAuthTokens? { tokens }

    func configure(clientID: String) { auth = GoogleOAuth(clientID: clientID) }

    func store(_ new: OAuthTokens?) {
        tokens = new
        if let new, let data = try? JSONEncoder().encode(new) {
            Keychain.write(data, Self.key)
        } else {
            Keychain.delete(Self.key)
        }
    }

    func exchange(code: String, verifier: String) async throws -> OAuthTokens {
        guard let auth else { throw OAuthError.invalidResponse }
        let (request, body) = auth.exchange(code: code, verifier: verifier)
        let result = try await transport.send(request, body: body)
        return try OAuthTokens.parse(status: result.status, data: result.data, previous: nil, now: Date())
    }

    func accessToken(forceRefresh: Bool) async throws -> String {
        guard let tokens, let auth else { throw DriveError.signedOut }
        if !forceRefresh, tokens.isFresh(now: Date()) { return tokens.accessToken }
        if let refreshing { return try await refreshing.value.accessToken }
        let task = Task { [transport] in
            let (request, body) = auth.refresh(token: tokens.refreshToken)
            let result = try await transport.send(request, body: body)
            return try OAuthTokens.parse(status: result.status, data: result.data, previous: tokens, now: Date())
        }
        refreshing = task
        defer { refreshing = nil }
        do {
            let fresh = try await task.value
            store(fresh)
            return fresh.accessToken
        } catch OAuthError.revoked {
            store(nil)
            throw DriveError.signedOut
        } catch is OAuthError {
            throw DriveError.busy("Token Google belum bisa diperbarui")
        } catch {
            throw DriveError.offline(error.localizedDescription)
        }
    }

    /// Mencabut izin di sisi Google, lalu menghapus token dari iPhone.
    func signOut() async {
        if let token = tokens?.refreshToken {
            var request = URLRequest(url: URL(string: "https://oauth2.googleapis.com/revoke")!)
            request.httpMethod = "POST"
            request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
            let value = token.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? ""
            _ = try? await transport.send(request, body: Data("token=\(value)".utf8))
        }
        store(nil)
    }
}

@MainActor
final class GoogleAccount: NSObject, ObservableObject, ASWebAuthenticationPresentationContextProviding {
    @Published private(set) var email: String?
    @Published private(set) var isSignedIn = false
    @Published private(set) var isBusy = false
    @Published var problem: String?

    let vault: TokenVault
    private var webSession: ASWebAuthenticationSession?

    init(clientID: String) {
        vault = TokenVault(clientID: clientID)
        super.init()
        Task { await refreshState() }
    }

    func refreshState() async {
        let tokens = await vault.current
        email = tokens?.email
        isSignedIn = tokens != nil
    }

    func signIn(clientID: String) async {
        guard let auth = GoogleOAuth(clientID: clientID) else {
            problem = "Client ID belum benar. Bentuknya: 1234-abcd.apps.googleusercontent.com"
            return
        }
        isBusy = true
        defer { isBusy = false }
        let verifier = Self.randomString(), state = Self.randomString()
        let challenge = GoogleOAuth.base64URL(Data(SHA256.hash(data: Data(verifier.utf8))))
        do {
            let callback = try await openBrowser(auth.authorizationURL(challenge: challenge, state: state), scheme: auth.redirectScheme)
            let code = try GoogleOAuth.code(from: callback, state: state)
            await vault.configure(clientID: clientID)
            let tokens = try await vault.exchange(code: code, verifier: verifier)
            guard tokens.canUseDrive else {
                problem = "Izin Google Drive tidak dicentang. Masuk lagi lalu centang akses Drive agar foto bisa diunggah."
                return
            }
            await vault.store(tokens)
            problem = nil
            await refreshState()
        } catch let error as ASWebAuthenticationSessionError where error.code == .canceledLogin {
            return
        } catch OAuthError.denied {
            problem = "Google menolak permintaan masuk. Bila status aplikasi OAuth masih Testing, pastikan email ini terdaftar sebagai penguji."
        } catch {
            problem = "Gagal masuk: \(error.localizedDescription)"
        }
    }

    func signOut() async {
        await vault.signOut()
        await refreshState()
    }

    private func openBrowser(_ url: URL, scheme: String) async throws -> URL {
        try await withCheckedThrowingContinuation { continuation in
            let session = ASWebAuthenticationSession(url: url, callbackURLScheme: scheme) { callback, error in
                if let callback { continuation.resume(returning: callback) } else {
                    continuation.resume(throwing: error ?? OAuthError.missingCode)
                }
            }
            session.presentationContextProvider = self
            webSession = session
            session.start()
        }
    }

    nonisolated func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        MainActor.assumeIsolated { UIApplication.shared.activeWindow ?? ASPresentationAnchor() }
    }

    private static func randomString() -> String {
        var bytes = [UInt8](repeating: 0, count: 48)
        let status = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        precondition(status == errSecSuccess, "Generator acak sistem gagal")
        return GoogleOAuth.base64URL(Data(bytes))
    }
}

extension UIApplication {
    var activeWindow: UIWindow? {
        let scenes = connectedScenes.compactMap { $0 as? UIWindowScene }
        let scene = scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
        return scene?.windows.first(where: \.isKeyWindow) ?? scene?.windows.first
    }

    var topController: UIViewController? {
        var top = activeWindow?.rootViewController
        while let presented = top?.presentedViewController, !presented.isBeingDismissed { top = presented }
        return top
    }
}
