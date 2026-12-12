import SwiftUI

/// Redesign stage 2: Settings opens إضافاتي at one of its cards (debrid services, subtitle services, Trakt). Settings
/// sets the card just before it presents the page; the page reads it once when it appears, scrolls there and clears
/// it. Opening the page from anywhere else leaves it nil, so the page opens at its top as before.
enum SourcesFocus {
    enum Target: String {
        case debrid, subtitles, trakt

        /// The scroll anchor of the card on the page.
        var anchor: String { "sources.anchor.\(rawValue)" }
    }

    @MainActor static var pending: Target?

    /// The card to open at, once (cleared on read).
    @MainActor static func take() -> Target? {
        let t = pending
        pending = nil
        return t
    }
}
