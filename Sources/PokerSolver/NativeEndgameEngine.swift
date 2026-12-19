import PTEndgame
import PokerCore

/// The real endgame engine: hands one text request to the native library built from `Solver/endgame`
/// and returns its text response. The text contract is `Solver/PROTOCOL.md`; this type adds nothing to it.
///
/// The library keeps its last calculation behind its own lock, so one value of this type may be shared
/// by every table and called from any task. A call blocks for as long as the calculation takes
/// (the request carries its own time limit), so it must never be made on the main actor.
public struct NativeEndgameEngine: EndgameEngine {
    /// Room for the largest possible answer including per-action expected values: 512 KB.
    static let responseCapacity = 524_288
    /// A second attempt is made only if the library reports an answer longer than the first buffer.
    static let attempts = 2

    public init() {}

    public func cancel() {
        pt_endgame_cancel()
    }

    public func query(_ request: String) throws -> String {
        var capacity = Self.responseCapacity
        for _ in 0..<Self.attempts {
            var buffer = [CChar](repeating: 0, count: capacity)
            // Must match `pt_endgame_query` in `Solver/endgame/include/pt_endgame.h`: the return value is
            // the answer's full length without its terminator, so a value at or above the capacity
            // means the text in the buffer was cut short and must not be read as an answer.
            let length = Int(pt_endgame_query(request, &buffer, Int32(capacity)))
            if length < capacity { return buffer.withUnsafeBufferPointer { String(cString: $0.baseAddress!) } }
            capacity = length + 1
        }
        throw NativeEndgameError.answerTooLong
    }
}

/// Failures of the native boundary itself; failures of a calculation arrive as text and are the codec's to read.
public enum NativeEndgameError: Error, Equatable, Sendable {
    case answerTooLong
}
