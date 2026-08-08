import Foundation

/// Minimal JWT inspection — enough to read the expiry of the Hobby API token
/// (valid for one year) so the app can warn before it lapses. No signature
/// verification: the token is a *credential we present*, not one we validate.
public enum JWT {
    public struct Claims: Decodable, Sendable {
        public let exp: Double?
        public let iat: Double?

        public var expiresAt: Date? { exp.map(Date.init(timeIntervalSince1970:)) }
        public var issuedAt: Date? { iat.map(Date.init(timeIntervalSince1970:)) }
    }

    public enum Error: Swift.Error {
        case malformed
    }

    public static func claims(of token: String) throws -> Claims {
        let segments = token.split(separator: ".")
        guard segments.count == 3 else { throw Error.malformed }
        guard let payload = decodeBase64URL(String(segments[1])) else { throw Error.malformed }
        return try JSONDecoder().decode(Claims.self, from: payload)
    }

    /// Expiry date of the token, or nil when the token has no `exp` claim.
    public static func expiry(of token: String) -> Date? {
        (try? claims(of: token))?.expiresAt
    }

    private static func decodeBase64URL(_ input: String) -> Data? {
        var base64 = input
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        while base64.count % 4 != 0 { base64.append("=") }
        return Data(base64Encoded: base64)
    }
}
