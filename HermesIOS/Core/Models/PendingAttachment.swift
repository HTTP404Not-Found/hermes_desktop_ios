import Foundation

/// An image the user picked for the next message. It stays on the phone until
/// the turn is sent: the gateway queues an attachment on the live session, and
/// that session is reaped when the socket drops.
struct PendingImage: Identifiable, Hashable, Sendable {
    let id = UUID()
    let jpegData: Data
    /// A small copy for the composer's strip, so the strip never decodes the
    /// full image.
    let thumbnail: Data
    let filename: String
}
