import Foundation
import SwiftJSXAgent

/// What a run may spend: its budget and, on OpenRouter, the account's balance. A key's limit
/// can be more than the account has (and topping up can be automatic), so the balance is what
/// counts, less what to leave in it.
actor Purse {
    let budget: Double?
    let keep: Double
    private let openRouterKey: String?
    private(set) var spent = 0.0
    private var balance: (dollars: Double, at: ContinuousClock.Instant)?

    init(budget: Double?, keep: Double, openRouterKey: String?) {
        self.budget = budget
        self.keep = keep
        self.openRouterKey = openRouterKey
    }

    func spend(_ dollars: Double) {
        spent += dollars
        if let balance { self.balance = (balance.dollars - dollars, balance.at) }
    }

    /// Why nothing more can be spent; nil while there's money.
    func empty() async -> String? {
        if let budget, spent >= budget { return String(format: "The budget of $%.2f is spent", budget) }
        guard let openRouterKey else { return nil }
        if balance.map({ ContinuousClock.now - $0.at > .seconds(20) }) ?? true {
            guard let fresh = await Self.balance(key: openRouterKey) else { return "Couldn't read the OpenRouter balance" }
            balance = (fresh, .now)
        }
        guard let balance, balance.dollars > keep else {
            return String(format: "$%.2f is left on the OpenRouter account (keeping $%.2f)", balance?.dollars ?? 0, keep)
        }
        return nil
    }

    private static func balance(key: String) async -> Double? {
        var request = URLRequest(url: URL(string: "https://openrouter.ai/api/v1/credits")!)
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        guard let (data, _) = try? await URLSession.shared.data(for: request), let credits = JSON.parse(data)?["data"],
              let bought = credits["total_credits"]?.number, let used = credits["total_usage"]?.number else { return nil }
        return bought - used
    }
}
