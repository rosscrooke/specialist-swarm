import Foundation

public enum PigeonHTTPError: Error, LocalizedError, Equatable, Sendable {
    /// The server is not running or not reachable at `baseURL`.
    case unreachable(baseURL: URL)
    /// The request exceeded its timeout.
    case timedOut(url: URL?)
    /// Non-2xx status, with FastAPI's `{"detail": …}` message when there is one.
    case status(code: Int, detail: String?)
    /// The body did not match the expected shape.
    case decoding(endpoint: String, message: String)
    /// The response was not HTTP.
    case invalidResponse

    public var statusCode: Int? {
        if case .status(let code, _) = self { return code }
        return nil
    }

    public var detail: String? {
        if case .status(_, let detail) = self { return detail }
        return nil
    }

    public var errorDescription: String? {
        switch self {
        case .unreachable(let baseURL):
            return "Serveur Pigeon injoignable à \(baseURL.absoluteString). Lancez `uv run pigeon serve`."
        case .timedOut:
            return "Le serveur Pigeon n'a pas répondu à temps."
        case .status(let code, let detail):
            let fallback = switch code {
            case 404: "Élément introuvable."
            case 409: "Cette demande a déjà été traitée."
            case 502: "Gmail a renvoyé une erreur."
            default: HTTPURLResponse.localizedString(forStatusCode: code)
            }
            return "Erreur \(code) : \(detail ?? fallback)"
        case .decoding(let endpoint, let message):
            return "Réponse inattendue du serveur (\(endpoint)) : \(message)"
        case .invalidResponse:
            return "Réponse invalide du serveur Pigeon."
        }
    }

    /// Builds the error for a non-2xx response, extracting FastAPI's `detail`
    /// (a string, or a list of `{loc, msg, type}` validation errors).
    static func fromStatus(_ code: Int, body: Data) -> PigeonHTTPError {
        .status(code: code, detail: detailMessage(from: body))
    }

    static func detailMessage(from body: Data) -> String? {
        if let object = try? JSONSerialization.jsonObject(with: body) as? [String: Any], let detail = object["detail"] {
            if let string = detail as? String { return string }
            if let list = detail as? [[String: Any]] {
                let lines = list.map { item -> String in
                    let message = item["msg"] as? String ?? "\(item)"
                    let loc = (item["loc"] as? [Any])?.map { "\($0)" }.joined(separator: ".")
                    return loc.map { "\($0): \(message)" } ?? message
                }
                return lines.joined(separator: "; ")
            }
            return "\(detail)"
        }
        let text = String(decoding: body, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }

    /// Maps a transport error to a friendlier case; other errors pass through unchanged.
    static func mapTransport(_ error: Error, baseURL: URL) -> Error {
        guard let urlError = error as? URLError else { return error }
        switch urlError.code {
        case .cannotConnectToHost, .cannotFindHost, .dnsLookupFailed, .notConnectedToInternet:
            return PigeonHTTPError.unreachable(baseURL: baseURL)
        case .timedOut:
            return PigeonHTTPError.timedOut(url: urlError.failingURL)
        default:
            return error
        }
    }
}
