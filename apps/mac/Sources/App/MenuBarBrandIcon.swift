import AppKit

/// the badge is the persistent indicator the hud deliberately is not (ADR
/// 0040): it wears what `DictationCoordinator.badgeLook` says, a take, a
/// meeting's phase, a call nobody records or a setup gap.
@MainActor
enum MenuBarBrandIcon {
    /// the actual brand badge, full color, wearing `look`'s mark.
    /// non-template by design: the logo is the logo, everywhere (user
    /// directive).
    static func image(for look: BadgeLook) -> NSImage {
        guard let base = NSImage(named: "MenuBarBadge") else {
            return fallback(for: look)
        }
        base.size = BadgeMarks.size
        base.isTemplate = false

        let image = BadgeMarks.image(for: look, on: base)
        if let description = accessibilityDescription(for: look) {
            image.accessibilityDescription = description
        }
        return image
    }

    /// what VoiceOver hears for the image itself; the menu bar item's
    /// label says the state in words on top of this. the bare badge keeps
    /// the asset's own.
    private static func accessibilityDescription(
        for look: BadgeLook
    ) -> String? {
        switch look {
        case .idle: nil
        case .dictating: "Muninn recording"
        case .callNotRecorded: "Muninn, a call is on"
        // worn while a meeting gets ready and while one is written out:
        // the menu bar item's label says which.
        case .gettingReady: "Muninn busy with a meeting"
        case .recordingMeeting: "Muninn recording a meeting"
        case .meetingProblem: "Muninn has a problem with the meeting"
        case .needsSetup: "Muninn needs setup"
        }
    }

    /// only a build with a broken asset catalog lands here: a system glyph,
    /// so the item is never blank.
    private static func fallback(for look: BadgeLook) -> NSImage {
        let warns = look == .needsSetup || look == .meetingProblem
        let fallback = NSImage(
            systemSymbolName: warns
                ? "exclamationmark.triangle.fill"
                : "mic.fill",
            accessibilityDescription: accessibilityDescription(for: look)
                ?? "Muninn"
        ) ?? NSImage()
        fallback.isTemplate = true
        return fallback
    }
}
