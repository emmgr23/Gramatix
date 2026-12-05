//
//  UsageStore.swift
//  Grammatix
//
//  Tracks AI token usage PER CONNECTION (API profile), so the user sees exactly
//  what they spend on each provider they've connected (Groq, a custom endpoint,
//  Claude…). Counts are ESTIMATED from prompt + response length (~4 chars/token),
//  which works for every backend — cloud or local — without provider-specific
//  plumbing. Each connection has its own running counter (resettable) and its own
//  per-day history for a small chart. Stored locally.
//

import Foundation
import Combine

/// One day's estimated token total (Identifiable so it can drive a Swift chart).
struct UsageDay: Identifiable, Equatable {
    let date: Date
    let tokens: Int
    var id: Date { date }
}

@MainActor
final class UsageStore: ObservableObject {

    /// profileID → ("yyyy-MM-dd" → estimated tokens).
    @Published private(set) var daily: [String: [String: Int]] = [:]
    /// profileID → running total since that connection's last reset.
    @Published private(set) var totals: [String: Int] = [:]
    /// profileID → ("yyyy-MM-dd" → number of API requests).
    @Published private(set) var requestsDaily: [String: [String: Int]] = [:]
    /// profileID → running request count since that connection's last reset.
    @Published private(set) var requestTotals: [String: Int] = [:]
    /// profileID → when its counter was last reset (or first used).
    @Published private(set) var resets: [String: Date] = [:]

    private let defaults = UserDefaults.standard
    private let dailyKey = "usageDailyByProfile"
    private let totalKey = "usageTotalsByProfile"
    private let reqDailyKey = "usageRequestsDailyByProfile"
    private let reqTotalKey = "usageRequestTotalsByProfile"
    private let resetKey = "usageResetsByProfile"
    private let historyDays = 400

    init() { load() }

    // MARK: Recording

    /// Record ONE completed API request on `profileID` (always counts the request;
    /// adds the estimated tokens when `n > 0`).
    func record(profileID: String, estimatedTokens n: Int) {
        guard !profileID.isEmpty else { return }
        let today = Self.dayKey(Date())
        // Request count (every call, even a 0-token one).
        var rdays = requestsDaily[profileID] ?? [:]
        rdays[today, default: 0] += 1
        requestsDaily[profileID] = trim(rdays)
        requestTotals[profileID, default: 0] += 1
        // Token estimate.
        if n > 0 {
            var days = daily[profileID] ?? [:]
            days[today, default: 0] += n
            daily[profileID] = trim(days)
            totals[profileID, default: 0] += n
        }
        if resets[profileID] == nil { resets[profileID] = Date() }   // first use
        save()
    }

    /// Reset one connection's running counters — tokens AND requests (the per-day
    /// history stays for the chart).
    func reset(profileID: String) {
        totals[profileID] = 0
        requestTotals[profileID] = 0
        resets[profileID] = Date()
        save()
    }

    // MARK: Reads

    func total(profileID: String) -> Int { totals[profileID] ?? 0 }
    func requestTotal(profileID: String) -> Int { requestTotals[profileID] ?? 0 }
    /// Tokens / requests recorded on ONE specific day (for the chart's per-bar detail).
    func tokens(on day: Date, profileID: String) -> Int {
        (daily[profileID] ?? [:])[Self.dayKey(day)] ?? 0
    }
    func requests(on day: Date, profileID: String) -> Int {
        (requestsDaily[profileID] ?? [:])[Self.dayKey(day)] ?? 0
    }
    func requests(lastDays n: Int, profileID: String) -> Int {
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        let days = requestsDaily[profileID] ?? [:]
        return (0..<n).reduce(0) { sum, offset in
            let day = cal.date(byAdding: .day, value: -offset, to: today) ?? today
            return sum + (days[Self.dayKey(day)] ?? 0)
        }
    }
    func resetDate(profileID: String) -> Date { resets[profileID] ?? Date() }

    /// The last `n` days (oldest → newest), zero-filled, for one connection.
    func recentDays(_ n: Int, profileID: String) -> [UsageDay] {
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        let days = daily[profileID] ?? [:]
        return (0..<n).reversed().map { offset in
            let day = cal.date(byAdding: .day, value: -offset, to: today) ?? today
            return UsageDay(date: day, tokens: days[Self.dayKey(day)] ?? 0)
        }
    }

    func total(lastDays n: Int, profileID: String) -> Int {
        recentDays(n, profileID: profileID).reduce(0) { $0 + $1.tokens }
    }

    // MARK: Helpers

    /// Formatter PARTAGÉ : `recentDays(30)` appelait `dayKey` 30 fois par rendu
    /// du graphe, et chaque appel allouait un DateFormatter neuf.
    private static let dayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    static func dayKey(_ date: Date) -> String {
        dayFormatter.string(from: date)
    }

    private func trim(_ days: [String: Int]) -> [String: Int] {
        guard days.count > historyDays else { return days }
        let cal = Calendar.current
        let cutoff = cal.date(byAdding: .day, value: -historyDays, to: cal.startOfDay(for: Date())) ?? Date()
        let cutoffKey = Self.dayKey(cutoff)
        return days.filter { $0.key >= cutoffKey }
    }

    // MARK: Persistence

    private func save() {
        if let d = try? JSONEncoder().encode(daily) { defaults.set(d, forKey: dailyKey) }
        if let t = try? JSONEncoder().encode(totals) { defaults.set(t, forKey: totalKey) }
        if let rd = try? JSONEncoder().encode(requestsDaily) { defaults.set(rd, forKey: reqDailyKey) }
        if let rt = try? JSONEncoder().encode(requestTotals) { defaults.set(rt, forKey: reqTotalKey) }
        if let r = try? JSONEncoder().encode(resets) { defaults.set(r, forKey: resetKey) }
    }

    private func load() {
        if let d = defaults.data(forKey: dailyKey),
           let v = try? JSONDecoder().decode([String: [String: Int]].self, from: d) { daily = v }
        if let d = defaults.data(forKey: totalKey),
           let v = try? JSONDecoder().decode([String: Int].self, from: d) { totals = v }
        if let d = defaults.data(forKey: reqDailyKey),
           let v = try? JSONDecoder().decode([String: [String: Int]].self, from: d) { requestsDaily = v }
        if let d = defaults.data(forKey: reqTotalKey),
           let v = try? JSONDecoder().decode([String: Int].self, from: d) { requestTotals = v }
        if let d = defaults.data(forKey: resetKey),
           let v = try? JSONDecoder().decode([String: Date].self, from: d) { resets = v }
    }
}
