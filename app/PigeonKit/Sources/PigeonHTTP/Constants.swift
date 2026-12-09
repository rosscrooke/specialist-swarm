import Foundation

enum HTTPConstants {
    /// `POST /runs` runs the whole swarm synchronously on the server: minutes.
    static let runTimeout: TimeInterval = 15 * 60
    /// `POST /mails/{id}/chat`: idle time allowed between two streamed blocks.
    static let chatTimeout: TimeInterval = 5 * 60
}
