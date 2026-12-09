import Foundation

enum HTTPConstants {
    /// Shown when the server has no `POST /mails/{id}/send` route yet.
    static let sendUnavailable = "L'envoi n'est pas encore disponible sur le serveur Pigeon (route POST /mails/{id}/send manquante)."
    /// `POST /runs` runs the whole swarm synchronously on the server: minutes.
    static let runTimeout: TimeInterval = 15 * 60
    /// `POST /mails/{id}/chat`: idle time allowed between two streamed blocks.
    static let chatTimeout: TimeInterval = 5 * 60
}
