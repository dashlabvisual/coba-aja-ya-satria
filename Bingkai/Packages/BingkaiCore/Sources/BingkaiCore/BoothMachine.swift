import Foundation

/// Alur layar tamu sebagai mesin status murni: masukan `Input`, keluaran `Effect`.
/// Tampilan dan kamera hanya menjalankan efek, jadi seluruh alur bisa dites.
public struct BoothMachine: Sendable {
    public enum Phase: Equatable, Sendable {
        case attract
        case choosingTemplate
        case countdown(shot: Int, remaining: Int)
        /// Shutter sudah dipicu (atau menunggu fotografer), foto belum tiba.
        case waiting(shot: Int)
        case review(shot: Int, remaining: Int)
        case composing
        case result(remaining: Int)
        case failed(String)
    }

    public enum Input: Equatable, Sendable {
        case start(templateCount: Int, shotCount: Int)
        case choose(shotCount: Int)
        case tick
        case photo(UUID)
        case accept
        case retake
        case composed
        case failure(String)
        case retry
        /// Sentuhan tamu di layar hasil, menunda kembali ke layar awal.
        case interact
        case finish
    }

    public enum Effect: Equatable, Sendable {
        case fireShutter
        case compose([UUID])
        case discard(UUID)
        case reset
    }

    public struct Config: Equatable, Sendable {
        public var countdown: Int
        public var review: Int
        public var allowRetake: Bool
        public var resultTimeout: Int
        /// Batas menunggu foto tiba. Transfer RAW lewat USB bisa memakan beberapa detik.
        public var photoTimeout: Int

        public init(countdown: Int = 5, review: Int = 4, allowRetake: Bool = true, resultTimeout: Int = 45, photoTimeout: Int = 30) {
            self.countdown = countdown
            self.review = review
            self.allowRetake = allowRetake
            self.resultTimeout = resultTimeout
            self.photoTimeout = photoTimeout
        }

        public init(_ capture: CaptureSettings) {
            self.init(
                countdown: capture.countdownSeconds, review: capture.reviewSeconds,
                allowRetake: capture.allowRetake, resultTimeout: capture.resultTimeoutSeconds
            )
        }
    }

    public private(set) var phase: Phase = .attract
    public private(set) var shots: [UUID] = []
    public private(set) var shotCount = 1
    public var config: Config
    private var waited = 0

    public init(config: Config) { self.config = config }

    public mutating func handle(_ input: Input) -> [Effect] {
        switch (phase, input) {
        case (.attract, .start(let templates, let count)):
            shots = []
            guard templates <= 1 else {
                phase = .choosingTemplate
                return []
            }
            shotCount = max(count, 1)
            return begin(shot: 0)

        case (.choosingTemplate, .choose(let count)):
            shotCount = max(count, 1)
            return begin(shot: 0)

        case (.countdown(let shot, let remaining), .tick):
            if remaining > 1 {
                phase = .countdown(shot: shot, remaining: remaining - 1)
                return []
            }
            return fire(shot: shot)

        case (.waiting(let shot), .tick):
            waited += 1
            if waited >= config.photoTimeout {
                phase = .failed("Foto \(shot + 1) belum diterima dari kamera.")
            }
            return []

        // Fotografer boleh menekan shutter di bodi kamera sebelum hitungan habis.
        case (.countdown(let shot, _), .photo(let id)), (.waiting(let shot), .photo(let id)):
            return accept(id, shot: shot)

        // Transfer lambat: foto yang datang setelah batas waktu tetap dipakai.
        case (.failed, .photo(let id)) where shots.count < shotCount:
            return accept(id, shot: shots.count)

        // Jepretan susulan saat meninjau menggantikan foto yang sedang ditampilkan.
        case (.review(let shot, _), .photo(let id)):
            let replaced = shots[shot]
            shots[shot] = id
            phase = .review(shot: shot, remaining: config.review)
            return [.discard(replaced)]

        case (.review(let shot, let remaining), .tick):
            if remaining > 1 {
                phase = .review(shot: shot, remaining: remaining - 1)
                return []
            }
            return advance(after: shot)

        case (.review(let shot, _), .accept):
            return advance(after: shot)

        case (.review(let shot, _), .retake) where config.allowRetake:
            let dropped = shots.removeLast()
            return [.discard(dropped)] + begin(shot: shot)

        case (.composing, .composed):
            phase = .result(remaining: config.resultTimeout)
            return []

        case (.result(let remaining), .tick):
            if remaining > 1 {
                phase = .result(remaining: remaining - 1)
                return []
            }
            return reset()

        case (.result, .interact):
            phase = .result(remaining: config.resultTimeout)
            return []

        case (.attract, .failure):
            return []

        case (_, .failure(let message)):
            phase = .failed(message)
            return []

        case (.failed, .retry):
            return shots.count >= shotCount ? compose() : begin(shot: shots.count)

        case (_, .finish):
            return reset()

        default:
            return []
        }
    }

    private mutating func begin(shot: Int) -> [Effect] {
        guard config.countdown > 0 else { return fire(shot: shot) }
        phase = .countdown(shot: shot, remaining: config.countdown)
        return []
    }

    private mutating func fire(shot: Int) -> [Effect] {
        waited = 0
        phase = .waiting(shot: shot)
        return [.fireShutter]
    }

    private mutating func accept(_ id: UUID, shot: Int) -> [Effect] {
        shots.append(id)
        guard config.review > 0 else { return advance(after: shot) }
        phase = .review(shot: shot, remaining: config.review)
        return []
    }

    private mutating func advance(after shot: Int) -> [Effect] {
        shot + 1 < shotCount ? begin(shot: shot + 1) : compose()
    }

    private mutating func compose() -> [Effect] {
        phase = .composing
        return [.compose(shots)]
    }

    private mutating func reset() -> [Effect] {
        phase = .attract
        shots = []
        return [.reset]
    }
}
