import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// OAuth 2.0 untuk aplikasi terpasang (PKCE, tanpa client secret).
public struct GoogleOAuth: Sendable {
    public let clientID: String

    /// Hanya berkas yang dibuat aplikasi ini; Bingkai tidak bisa membaca isi Drive lainnya.
    public static let scopes = ["https://www.googleapis.com/auth/drive.file", "openid", "email"]
    static let suffix = ".apps.googleusercontent.com"

    public init?(clientID raw: String) {
        let id = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard id.hasSuffix(Self.suffix), id.count > Self.suffix.count else { return nil }
        clientID = id
    }

    public var redirectScheme: String { "com.googleusercontent.apps." + clientID.dropLast(Self.suffix.count) }
    public var redirectURI: String { redirectScheme + ":/oauth2redirect" }

    public func authorizationURL(challenge: String, state: String) -> URL {
        var parts = URLComponents(string: "https://accounts.google.com/o/oauth2/v2/auth")!
        parts.queryItems = [
            .init(name: "client_id", value: clientID),
            .init(name: "redirect_uri", value: redirectURI),
            .init(name: "response_type", value: "code"),
            .init(name: "scope", value: Self.scopes.joined(separator: " ")),
            .init(name: "code_challenge", value: challenge),
            .init(name: "code_challenge_method", value: "S256"),
            .init(name: "state", value: state),
            .init(name: "prompt", value: "consent select_account"),
        ]
        return parts.url!
    }

    /// Mengambil kode dari URL balik. `state` wajib cocok untuk mencegah CSRF.
    public static func code(from callback: URL, state: String) throws -> String {
        let items = URLComponents(url: callback, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func value(_ name: String) -> String? { items.first { $0.name == name }?.value }
        if let error = value("error") { throw OAuthError.denied(error) }
        guard value("state") == state else { throw OAuthError.stateMismatch }
        guard let code = value("code"), !code.isEmpty else { throw OAuthError.missingCode }
        return code
    }

    public func exchange(code: String, verifier: String) -> (URLRequest, Data) {
        form([
            ("client_id", clientID), ("code", code), ("code_verifier", verifier),
            ("grant_type", "authorization_code"), ("redirect_uri", redirectURI),
        ])
    }

    public func refresh(token: String) -> (URLRequest, Data) {
        form([("client_id", clientID), ("refresh_token", token), ("grant_type", "refresh_token")])
    }

    private func form(_ fields: [(String, String)]) -> (URLRequest, Data) {
        var request = URLRequest(url: URL(string: "https://oauth2.googleapis.com/token")!)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        let allowed = CharacterSet.alphanumerics.intersection(CharacterSet(charactersIn: "\u{0}"..."\u{7F}"))
            .union(CharacterSet(charactersIn: "-._~"))
        let body = fields.map { "\($0)=\($1.addingPercentEncoding(withAllowedCharacters: allowed) ?? "")" }
            .joined(separator: "&")
        return (request, Data(body.utf8))
    }

    public static func base64URL(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}

public enum OAuthError: Error, Equatable {
    case denied(String), stateMismatch, missingCode, invalidResponse
    /// Izin dicabut atau kedaluwarsa; pengguna harus masuk lagi.
    case revoked
}

public struct OAuthTokens: Codable, Equatable, Sendable {
    public var accessToken: String
    public var refreshToken: String
    public var expiresAt: Date
    public var email: String?
    public var grantedScopes: [String]

    public init(accessToken: String, refreshToken: String, expiresAt: Date, email: String?, grantedScopes: [String]) {
        self.accessToken = accessToken
        self.refreshToken = refreshToken
        self.expiresAt = expiresAt
        self.email = email
        self.grantedScopes = grantedScopes
    }

    /// Pengguna bisa menghapus centang izin Drive di layar persetujuan Google.
    public var canUseDrive: Bool { grantedScopes.contains(GoogleOAuth.scopes[0]) }

    public func isFresh(now: Date) -> Bool { expiresAt.timeIntervalSince(now) > 60 }

    /// Google tidak selalu mengirim ulang refresh token, jadi yang lama dipertahankan.
    public static func parse(status: Int, data: Data, previous: OAuthTokens?, now: Date) throws -> OAuthTokens {
        struct Body: Decodable {
            var access_token: String?
            var refresh_token: String?
            var expires_in: Double?
            var id_token: String?
            var scope: String?
            var error: String?
        }
        let body = try? JSONDecoder().decode(Body.self, from: data)
        if body?.error == "invalid_grant" { throw OAuthError.revoked }
        guard status == 200, let body, let access = body.access_token,
              let refresh = body.refresh_token ?? previous?.refreshToken else { throw OAuthError.invalidResponse }
        return OAuthTokens(
            accessToken: access, refreshToken: refresh,
            expiresAt: now.addingTimeInterval(body.expires_in ?? 3600),
            email: body.id_token.flatMap(email(fromIDToken:)) ?? previous?.email,
            grantedScopes: body.scope?.split(separator: " ").map(String.init) ?? previous?.grantedScopes ?? []
        )
    }

    /// Hanya untuk ditampilkan. Token datang langsung dari Google lewat TLS.
    static func email(fromIDToken token: String) -> String? {
        let parts = token.split(separator: ".")
        guard parts.count == 3 else { return nil }
        var payload = parts[1].replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        payload += String(repeating: "=", count: (4 - payload.count % 4) % 4)
        guard let data = Data(base64Encoded: payload),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        return json["email"] as? String
    }
}
