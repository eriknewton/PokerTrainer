import Foundation
import Observation
import PokerCore

/// Observable, versioned local hand history with atomic off-main-actor saves, memoized summaries,
/// and preservation of unreadable files.
/// Two files: the newest hands with the coach's full feedback (capped), and a lasting ledger of every
/// hand's facts (never capped) that the Patterns screen reads.
@MainActor @Observable public final class HistoryStore {
    public static let maximumHands = 300
    public static let formatVersion = 1
    public static let fileName = "hand-history.json"
    public static let directoryName = "PokerTrainer"
    private static let ioQueue = DispatchQueue(label: "PokerTrainer.HistoryStore.io", qos: .utility)

    public private(set) var records: [HandRecord] = []
    public private(set) var lifetimeNetChips = 0
    /// Every hand ever recorded, oldest first.
    public private(set) var ledger: [LedgerHand] = []
    public private(set) var notice: String?
    @ObservationIgnored private let primaryFileURL: URL
    public var fileURL: URL {
        Self.ioQueue.sync {}
        return primaryFileURL
    }
    public var ledgerURL: URL {
        Self.ioQueue.sync {}
        return ledgerFile.url
    }
    @ObservationIgnored private let ledgerFile: HandLedgerFile
    @ObservationIgnored private var ledgerIDs = Set<UUID>()
    @ObservationIgnored private var protectsUnreadableFile = false
    // Remember evicted identities for this run. On reload only retained IDs are available:
    // the v1 archive deliberately adds a total only, not an unbounded identity ledger.
    @ObservationIgnored private var countedHandIDs = Set<UUID>()
    /// Monotonic counter bumped whenever records or ledger change, used to memoize expensive derivations.
    @ObservationIgnored private var revision = 0
    @ObservationIgnored private var summaryCache: (revision: Int, value: HistorySummary)?
    @ObservationIgnored private var patternsCache: [TableKind?: (revision: Int, value: PlayPatterns)] = [:]
    @ObservationIgnored private var readCache: [Int: (revision: Int, value: PlayerRead)] = [:]

    private struct Archive: Codable {
        let version: Int
        let hands: [HandRecord]
        let lifetimeNetChips: Int?
    }
    private struct Version: Decodable { let version: Int }
    private enum ArchiveError: Error { case unsupportedVersion }

    public init(directory: URL? = nil) {
        let directory =
            directory
            ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(Self.directoryName, isDirectory: true)
        primaryFileURL = directory.appendingPathComponent(Self.fileName)
        ledgerFile = HandLedgerFile(url: directory.appendingPathComponent(HandLedgerFile.fileName))
        // Ensure any queued background saves to disk have finished before reading.
        Self.ioQueue.sync {}
        load()
        loadLedger()
    }

    /// Memoized summary over `records`, recomputed only when history changes rather than on every view tick.
    public var summary: HistorySummary {
        if let cached = summaryCache, cached.revision == revision { return cached.value }
        let computed = HistorySummary(records: records)
        summaryCache = (revision, computed)
        return computed
    }

    /// Memoized `PlayPatterns` for one table (or all tables when nil).
    public func patterns(for table: TableKind?) -> PlayPatterns {
        if let cached = patternsCache[table], cached.revision == revision { return cached.value }
        let computed = PlayPatterns(ledger: ledger, table: table)
        patternsCache[table] = (revision, computed)
        return computed
    }

    /// Memoized recency-decayed `PlayerRead`, optionally scoped to cash vs. tournament hands.
    public func playerRead(isTournament: Bool? = nil) -> PlayerRead {
        let key = isTournament == nil ? 0 : (isTournament == true ? 1 : 2)
        if let cached = readCache[key], cached.revision == revision { return cached.value }
        let computed = GameSession.read(from: ledger, isTournament: isTournament)
        readCache[key] = (revision, computed)
        return computed
    }

    /// Waits for all queued off-main-actor saves to complete on disk.
    public func flush() {
        Self.ioQueue.sync {}
    }

    /// Adds a hand once by identity, retaining the newest dates even when input arrives out of order.
    /// The ledger entry carries facts the detailed record lacks (actions, table, pot); without one, the
    /// facts are rebuilt from the record.
    public func append(_ record: HandRecord) { append(record, ledger: nil) }
    public func append(_ record: HandRecord, ledger hand: LedgerHand?) {
        guard countedHandIDs.insert(record.id).inserted else { return }
        // The bankroll is cash chips; tournament chips are a separate currency.
        if !record.isTournament { lifetimeNetChips += record.netChips }
        records = Self.newest(records + [record])
        revision += 1
        save()
        appendToLedger([hand ?? LedgerHand(record: record)])
    }

    /// Removes both history files cleanly before clearing memory; restores the primary file if removing
    /// the ledger fails so disk and memory never enter a split-brain state.
    public func clear() {
        Self.ioQueue.sync {}
        let manager = FileManager.default
        let primaryExists = manager.fileExists(atPath: primaryFileURL.path)
        let backupURL = primaryFileURL.deletingLastPathComponent().appendingPathComponent(
            ".\(Self.fileName).clearing-\(UUID().uuidString)")
        do {
            if primaryExists { try manager.moveItem(at: primaryFileURL, to: backupURL) }
            do {
                try ledgerFile.remove()
            } catch {
                if primaryExists { try? manager.moveItem(at: backupURL, to: primaryFileURL) }
                throw error
            }
            if primaryExists { try? manager.removeItem(at: backupURL) }
            records = []
            ledger = []
            ledgerIDs = []
            lifetimeNetChips = 0
            countedHandIDs = []
            protectsUnreadableFile = false
            notice = nil
            revision += 1
        } catch { notice = "History could not be cleared; please try again." }
    }

    /// Transfers a notice to the screen so returning to the tab does not show it again.
    public func takeNotice() -> String? {
        defer { notice = nil }
        return notice
    }

    private static func newest(_ records: [HandRecord]) -> [HandRecord] {
        Array(
            records.sorted {
                $0.date == $1.date ? $0.id.uuidString < $1.id.uuidString : $0.date > $1.date
            }.prefix(maximumHands))
    }
    private func load() {
        do {
            try FileManager.default.createDirectory(
                at: primaryFileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        } catch {
            notice = "History could not be opened; new hands may not be saved."
            return
        }
        guard FileManager.default.fileExists(atPath: primaryFileURL.path) else { return }
        let data: Data
        do { data = try Data(contentsOf: primaryFileURL) } catch {
            protectsUnreadableFile = true
            notice = "History could not be read; the original file has been kept."
            return
        }
        do {
            let decoder = JSONDecoder()
            guard try decoder.decode(Version.self, from: data).version == Self.formatVersion else {
                throw ArchiveError.unsupportedVersion
            }
            let archive = try decoder.decode(Archive.self, from: data)
            records = Self.newest(archive.hands)
            countedHandIDs = Set(archive.hands.map(\.id))
            lifetimeNetChips =
                archive.lifetimeNetChips ?? archive.hands.filter { !$0.isTournament }.reduce(0) { $0 + $1.netChips }
        } catch {
            let timestamp = Date().ISO8601Format().replacingOccurrences(of: ":", with: "-")
            let backup = primaryFileURL.deletingLastPathComponent()
                .appendingPathComponent("\(Self.fileName).\(timestamp).\(UUID().uuidString).unreadable")
            do {
                try FileManager.default.moveItem(at: primaryFileURL, to: backup)
                notice = "Saved history could not be opened; it was kept aside and history is starting fresh."
            } catch {
                protectsUnreadableFile = true
                notice = "Saved history could not be opened or moved; the original file has been kept."
            }
        }
    }
    /// Reads the ledger, or starts it from the detailed hands already saved when it does not exist yet.
    private func loadLedger() {
        guard ledgerFile.exists else {
            appendToLedger(records.reversed().map(LedgerHand.init(record:)))
            return
        }
        guard let loaded = ledgerFile.load() else {
            if notice == nil {
                notice = "Your long-term record could not be read; the original file has been kept."
            }
            return
        }
        ledger = loaded.hands.sorted { $0.date < $1.date }
        ledgerIDs = Set(ledger.map(\.id))
        if loaded.unreadable > 0, notice == nil {
            notice =
                "\(loaded.unreadable) saved \(loaded.unreadable == 1 ? "hand" : "hands") could not be read and \(loaded.unreadable == 1 ? "was" : "were") left out of your patterns."
        }
    }
    private func appendToLedger(_ hands: [LedgerHand]) {
        let fresh = hands.filter { ledgerIDs.insert($0.id).inserted }
        guard !fresh.isEmpty else { return }
        ledger.append(contentsOf: fresh)
        revision += 1
        let targetFile = ledgerFile
        Self.ioQueue.async { [weak self] in
            do {
                try targetFile.append(fresh)
            } catch {
                Task { @MainActor [weak self] in
                    self?.notice =
                        "Your long-term record could not be saved; these hands count only until you close the app."
                }
            }
        }
    }
    private func save() {
        guard !protectsUnreadableFile else {
            notice = "New hands cannot be saved while the unreadable history file is protected."
            return
        }
        let targetURL = primaryFileURL
        let snapshot = Archive(version: Self.formatVersion, hands: records, lifetimeNetChips: lifetimeNetChips)
        Self.ioQueue.async { [weak self] in
            do {
                try FileManager.default.createDirectory(
                    at: targetURL.deletingLastPathComponent(), withIntermediateDirectories: true)
                let data = try JSONEncoder().encode(snapshot)
                try data.write(to: targetURL, options: .atomic)
            } catch {
                Task { @MainActor [weak self] in
                    self?.notice =
                        "History could not be saved; these hands are only available until you close the app."
                }
            }
        }
    }
}
