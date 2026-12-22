import Foundation

/// Every speech model the app can listen with, for either job — ADR 0040.
///
/// Dictation and meetings each keep their own pick from these, because the
/// two jobs want opposite things: 200 ms in English versus every language
/// and no hurry. Any model can do either job; the card says what it costs
/// in the job it is shown for, rather than leaving it to be discovered.
///
/// This fork listens in English, so parakeet ultra is the default for both
/// jobs: the most accurate of them in English, one ~600 mb download for
/// both, and fast enough to read a meeting as it goes. The original's
/// meeting default was whisper large-v3, the one model that can turn a
/// Hindi colleague into English (large-v3 turbo was fine-tuned on
/// transcription only and silently ignores the translate task); it stays a
/// card for that. Turbo stays as the "as spoken" choice for someone who
/// reads the language.
///
/// Parakeet is by far the fastest. Ultra and v3 know English and the
/// European languages, v2 English alone; anything else, Hindi included,
/// comes out as confident nonsense.
///
/// Parakeet ultra is moondream's post-training of v3, released 2026-09:
/// the same size, languages and speed, and more accurate in all of them —
/// in english, more than v2 too.
///
/// Whistle is Cactus Compute's, released 2026-10-02: 17 mb, on the cpu, in
/// English and six European languages. New enough that its card says so.
///
/// Stored by raw value in settings and in every spool's manifest: a case is
/// never renamed.
enum SpeechModel: String, CaseIterable, Codable, Identifiable, Sendable {
    case parakeetUltra
    case whisperLargeV3
    case whisperLargeV3Turbo
    case parakeetV3
    case parakeetV2
    case whistle

    /// The two places a model is picked for.
    enum Job: Sendable {
        case dictation
        case meetings
    }

    /// Whose code runs it, and so where its files are and what loads it.
    enum Family: Sendable {
        case parakeet
        case whisper
        case whistle
    }

    static let meetingDefault: SpeechModel = .parakeetUltra
    static let dictationDefault: SpeechModel = .parakeetUltra

    /// The cards a job shows, in the order it shows them: the job's own
    /// choice first. Meetings list them in declaration order, which is
    /// also the order `record with ▸` lists them in.
    static func cards(for job: Job) -> [SpeechModel] {
        switch job {
        case .dictation: [.parakeetUltra, .parakeetV2, .parakeetV3, .whisperLargeV3Turbo, .whisperLargeV3, .whistle]
        case .meetings: allCases
        }
    }

    var id: Self {
        self
    }

    /// Dictation's setting, as any build ever stored it. Before dictation
    /// could pick whisper its two choices were stored as "v2" and "v3".
    init?(storedDictationValue value: String) {
        switch value {
        case "v2": self = .parakeetV2
        case "v3": self = .parakeetV3
        default: self.init(rawValue: value)
        }
    }

    var family: Family {
        switch self {
        case .parakeetV2, .parakeetV3, .parakeetUltra: .parakeet
        case .whisperLargeV3, .whisperLargeV3Turbo: .whisper
        case .whistle: .whistle
        }
    }

    var shortName: String {
        switch self {
        case .whisperLargeV3: "Whisper large"
        case .whisperLargeV3Turbo: "Whisper turbo"
        case .parakeetV3: "Parakeet v3"
        case .parakeetV2: "Parakeet v2"
        case .parakeetUltra: "Parakeet Ultra"
        case .whistle: "Whistle"
        }
    }

    /// A word beside the name, for a model too new to have earned the
    /// trust the others have.
    var badge: String? {
        switch self {
        case .whistle: "Experimental"
        case .whisperLargeV3, .whisperLargeV3Turbo, .parakeetV3, .parakeetV2, .parakeetUltra: nil
        }
    }

    /// The long name: what VoiceOver reads and what a timing report says
    /// it was measured on.
    var displayName: String {
        switch self {
        case .whisperLargeV3: "Whisper large-v3"
        case .whisperLargeV3Turbo: "Whisper large-v3 turbo"
        case .parakeetV3: "Parakeet v3 (multilingual)"
        case .parakeetV2: "Parakeet v2 (English)"
        case .parakeetUltra: "Parakeet Ultra (multilingual)"
        case .whistle: "Whistle (Cactus Compute)"
        }
    }

    /// The one-line reason you'd pick it for this job — the tradeoff *is*
    /// the decision, so it goes on the card, not in a popup you learn from
    /// after.
    func trait(for job: Job) -> String {
        switch (job, self) {
        case (.dictation, .parakeetV2): "English · fastest"
        case (.dictation, .parakeetV3): "25 languages · a touch slower"
        case (.dictation, .parakeetUltra): "The most accurate in English · 25 languages · as fast as v3"
        case (.dictation, .whisperLargeV3Turbo): "Every language · slower than Parakeet"
        case (.dictation, .whisperLargeV3): "Every language · slowest, you'll wait for it"
        case (.meetings, .whisperLargeV3): "Every language, in English"
        case (.meetings, .whisperLargeV3Turbo): "Every language, as spoken · faster"
        case (.meetings, .parakeetV3): "Fast · English and European languages only · anything else comes out as nonsense"
        case (.meetings, .parakeetV2): "Fastest · English only · anything else comes out as nonsense"
        case (.meetings, .parakeetUltra): "The most accurate in English · fast · European languages too · anything else comes out as nonsense"
        case (.dictation, .whistle): "English and 6 European languages · a tiny download"
        case (.meetings, .whistle): "A tiny download · English and 6 European languages only · anything else comes out wrong"
        }
    }

    /// How long a dictation take waits on it before the press stops
    /// waiting (`TranscriptionDeadline`). Whisper large reads at a few
    /// times real time on a good day and slower cold, so a take gets its
    /// own length again; turbo, half that.
    var dictationPace: TranscriptionDeadline.Pace {
        switch self {
        case .parakeetV2, .parakeetV3, .parakeetUltra, .whistle: .parakeet
        case .whisperLargeV3Turbo: .init(floor: .seconds(10), perSecondOfAudio: 0.5)
        case .whisperLargeV3: .init(floor: .seconds(20), perSecondOfAudio: 1)
        }
    }

    /// One download serves both jobs: a model on disk for dictation is on
    /// disk for meetings.
    var approximateSize: String {
        switch self {
        case .whisperLargeV3: "~2.9 GB"
        case .whisperLargeV3Turbo: "~1.5 GB"
        case .parakeetV3: "~470 MB"
        case .parakeetV2: "~460 MB"
        case .parakeetUltra: "~600 MB"
        case .whistle: "~17 MB"
        }
    }

    /// WhisperKit's name for it, and the folder it lands in. Parakeet is
    /// not whisper's, and lives in FluidAudio's folder; nor is whistle.
    var whisperVariant: String? {
        switch self {
        case .whisperLargeV3: "openai_whisper-large-v3"
        case .whisperLargeV3Turbo: "openai_whisper-large-v3-v20240930_turbo"
        case .parakeetV3, .parakeetV2, .parakeetUltra, .whistle: nil
        }
    }

    /// Whether a meeting's far side comes out as English. Turbo cannot
    /// translate, so it transcribes — Hindi arrives in Devanagari, Hinglish
    /// keeps its English words in Latin script. Parakeet and whistle have
    /// no translate task at all. Dictation never translates: you are the one talking.
    var translatesToEnglish: Bool {
        self == .whisperLargeV3
    }
}

extension SpeechModel {
    /// What making a transcriber for a model that is not on this mac throws.
    /// Its own type, in a file the coordinator can see, because recovery
    /// answers it differently from every other failure: it reads the spool
    /// with a model that is there, or waits, and counts nothing against it.
    struct NotInstalled: Error, LocalizedError {
        let model: SpeechModel

        var errorDescription: String? {
            "\(model.shortName) is not on this Mac"
        }
    }
}
