import Foundation

/// an option that could appear on more than one surface is defined once,
/// here. settings is the only screen rendering these today — onboarding
/// omits them and lets the defaults stand — so this is a rule kept ahead of
/// the second screen, not a description of one.
enum DictationOption: CaseIterable, Identifiable, Sendable {
    case preRoll
    case soundFeedback

    var id: Self { self }

    var title: String {
        switch self {
        case .preRoll:
            "Pre-roll"
        case .soundFeedback:
            "Sound feedback"
        }
    }

    var explanation: String {
        switch self {
        case .preRoll:
            "Turn this on if your first word gets clipped — it keeps the mic open the whole time the app runs."
        case .soundFeedback:
            "A mic-switch click when listening starts and stops."
        }
    }
}
