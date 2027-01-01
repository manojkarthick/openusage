import Foundation

enum AntigravityError: Error, LocalizedError, Equatable {
    /// `agy` CLI is not installed or is too old to support `agy usage --json`.
    case cliNotInstalled
    /// `agy` is installed, but the user is not signed in.
    case notSignedIn
    /// `agy usage --json` returned an unexpected or malformed payload.
    case invalidResponse
    /// `agy usage --json` failed transiently or timed out.
    case unavailable

    var errorDescription: String? {
        switch self {
        case .cliNotInstalled:
            return "Install Antigravity CLI (agy) 1.5.22 or later, then try again."
        case .notSignedIn:
            return "Run `agy` to sign in and try again."
        case .invalidResponse:
            return "Antigravity CLI returned an unexpected response. Try again."
        case .unavailable:
            return "Antigravity usage is temporarily unavailable. Try again shortly."
        }
    }
}
