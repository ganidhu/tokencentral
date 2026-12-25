import Foundation

/// A model's public list price in US dollars per million tokens.
struct ModelPrice: Codable, Hashable, Sendable {
    let input: Double
    let output: Double
    let cacheRead: Double?
    let cacheWrite: Double?

    init(input: Double, output: Double, cacheRead: Double? = nil, cacheWrite: Double? = nil) {
        self.input = input
        self.output = output
        self.cacheRead = cacheRead
        self.cacheWrite = cacheWrite
    }

    /// The cost of one model's reported token split, or nil when the totals carry no split to price.
    func cost(of totals: UsageTotals) -> Double? {
        guard let total = totals[.tokens], total > 0 else { return nil }
        let inputTokens = totals[.inputTokens] ?? 0
        let cacheReadTokens = totals[.cacheReadTokens] ?? 0
        let cacheWriteTokens = totals[.cacheWriteTokens] ?? 0
        let outputTokens = totals[.outputTokens] ?? 0
        let split = inputTokens + cacheReadTokens + cacheWriteTokens + outputTokens
        guard split > 0 else { return nil }
        let other = max(0, total - split)
        return (
            inputTokens * input
                + cacheReadTokens * (cacheRead ?? input)
                + cacheWriteTokens * (cacheWrite ?? input)
                + outputTokens * output
                + other * input
        ) / 1_000_000
    }

    /// The cost of tokens reported without a split. The window's own input/cache/output mix is used when
    /// there is one; otherwise three quarters of the tokens are priced as input and one quarter as output.
    func cost(ofTotalTokens tokens: Double, mix: Mix?) -> Double {
        let perToken: Double
        if let mix, mix.total > 0 {
            perToken = (
                mix.input * input
                    + mix.cacheRead * (cacheRead ?? input)
                    + mix.cacheWrite * (cacheWrite ?? input)
                    + mix.output * output
                    + mix.other * input
            ) / mix.total
        } else {
            perToken = input * 0.75 + output * 0.25
        }
        return tokens * perToken / 1_000_000
    }

    /// The token kinds of a window, in raw counts.
    struct Mix: Hashable, Sendable {
        let input: Double
        let cacheRead: Double
        let cacheWrite: Double
        let output: Double
        let other: Double
        var total: Double { input + cacheRead + cacheWrite + output + other }
    }
}

/// Public model list prices, keyed by a normalized model name. The book is used only to estimate a
/// provider's cost when it reports tokens but no dollars; reported dollars are always preferred.
struct ModelPriceBook: Codable, Hashable, Sendable {
    var prices: [String: ModelPrice]

    init(prices: [String: ModelPrice]) {
        var normalized: [String: ModelPrice] = [:]
        for (name, price) in prices where !name.isEmpty {
            normalized[Self.normalize(name)] = price
        }
        self.prices = normalized
    }

    /// The public, machine-readable list prices this app refreshes from, maintained by LiteLLM under MIT.
    static let remoteURL = URL(string: "https://raw.githubusercontent.com/BerriAI/litellm/main/model_prices_and_context_window.json")!

    /// The offline fallback, taken from the public list prices at the time of the build.
    static let bundled = ModelPriceBook(prices: [
        "claude-opus-4-8": ModelPrice(input: 5, output: 25, cacheRead: 0.5, cacheWrite: 6.25),
        "claude-opus-4-6": ModelPrice(input: 5, output: 25, cacheRead: 0.5, cacheWrite: 6.25),
        "claude-opus-4-5": ModelPrice(input: 5, output: 25, cacheRead: 0.5, cacheWrite: 6.25),
        "claude-sonnet-4-6": ModelPrice(input: 3, output: 15, cacheRead: 0.3, cacheWrite: 3.75),
        "claude-sonnet-4-5": ModelPrice(input: 3, output: 15, cacheRead: 0.3, cacheWrite: 3.75),
        "claude-haiku-4-5": ModelPrice(input: 1, output: 5, cacheRead: 0.1, cacheWrite: 1.25),
        "gpt-5": ModelPrice(input: 1.25, output: 10, cacheRead: 0.125),
        "gpt-5.1": ModelPrice(input: 1.25, output: 10, cacheRead: 0.125),
        "gpt-5.2": ModelPrice(input: 1.75, output: 14, cacheRead: 0.175),
        "gpt-5.4": ModelPrice(input: 2.5, output: 15, cacheRead: 0.25),
        "gpt-5.5": ModelPrice(input: 5, output: 30, cacheRead: 0.5),
        "gpt-5.6": ModelPrice(input: 5, output: 30, cacheRead: 0.5, cacheWrite: 6.25),
        "gpt-5-codex": ModelPrice(input: 1.25, output: 10, cacheRead: 0.125),
        "gpt-5.1-codex": ModelPrice(input: 1.25, output: 10, cacheRead: 0.125),
        "gpt-5.2-codex": ModelPrice(input: 1.75, output: 14, cacheRead: 0.175),
        "gpt-5.3-codex": ModelPrice(input: 1.75, output: 14, cacheRead: 0.175),
        "gpt-5-mini": ModelPrice(input: 0.25, output: 2, cacheRead: 0.025),
        "gpt-5.4-mini": ModelPrice(input: 0.75, output: 4.5, cacheRead: 0.075),
        "gpt-5.4-nano": ModelPrice(input: 0.2, output: 1.25, cacheRead: 0.02),
        "o3": ModelPrice(input: 2, output: 8, cacheRead: 0.5),
        "o4-mini": ModelPrice(input: 1.1, output: 4.4, cacheRead: 0.275),
        "grok-4.3": ModelPrice(input: 1.25, output: 2.5, cacheRead: 0.2),
        "grok-4.5": ModelPrice(input: 2, output: 6, cacheRead: 0.5),
        "grok-4.6": ModelPrice(input: 2, output: 6, cacheRead: 0.5),
        "grok-4.7": ModelPrice(input: 2, output: 6, cacheRead: 0.5)
    ])

    /// A provider's estimated cost for a period, from its per-model token counts. Nil when no model in
    /// the reading has a known price, so an unknown model never counts as a free one.
    func estimatedCost(of usage: UsageDay) -> Double? {
        guard let models = usage.byModel, !models.isEmpty else { return nil }
        let mix = Self.mix(from: usage.totals)
        var dollars = 0.0
        var matched = false
        for (model, totals) in models {
            guard let price = price(for: model) else { continue }
            if let exact = price.cost(of: totals) {
                dollars += exact
                matched = true
            } else if let tokens = totals[.tokens], tokens > 0 {
                dollars += price.cost(ofTotalTokens: tokens, mix: mix)
                matched = true
            }
        }
        return matched ? dollars : nil
    }

    /// Parses the LiteLLM price table, keeping direct first-party chat and response models only so an
    /// Azure or Bedrock regional price cannot replace the provider's own.
    static func parseLiteLLM(_ data: Data) -> ModelPriceBook? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        var prices: [String: ModelPrice] = [:]
        for (name, value) in root {
            guard let entry = value as? [String: Any],
                  let mode = entry["mode"] as? String, mode == "chat" || mode == "responses",
                  let input = number(entry["input_cost_per_token"]), input > 0,
                  let output = number(entry["output_cost_per_token"]), output > 0,
                  let provider = entry["litellm_provider"] as? String, directProviders.contains(provider)
            else { continue }
            let cacheRead = number(entry["cache_read_input_token_cost"]).flatMap { $0 > 0 ? $0 * 1_000_000 : nil }
            let cacheWrite = number(entry["cache_creation_input_token_cost"]).flatMap { $0 > 0 ? $0 * 1_000_000 : nil }
            prices[name] = ModelPrice(
                input: input * 1_000_000, output: output * 1_000_000, cacheRead: cacheRead, cacheWrite: cacheWrite
            )
        }
        guard !prices.isEmpty else { return nil }
        return ModelPriceBook(prices: prices)
    }

    /// The price of a provider's model name, matching the same family across date stamps, effort
    /// suffixes, provider prefixes, and Cursor's reversed Claude names (claude-4.6-opus).
    func price(for model: String) -> ModelPrice? {
        let key = Self.normalize(model)
        guard !key.isEmpty else { return nil }
        if let exact = prices[key] { return exact }
        var best: (key: String, price: ModelPrice)?
        for (candidate, price) in prices {
            guard candidate.hasPrefix(key + "-") || key.hasPrefix(candidate + "-") else { continue }
            if best == nil || abs(candidate.count - key.count) < abs(best!.key.count - key.count) {
                best = (candidate, price)
            }
        }
        return best?.price
    }

    static func normalize(_ raw: String) -> String {
        var value = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if let slash = value.lastIndex(of: "/") { value = String(value[value.index(after: slash)...]) }
        value = strippingDate(value)
        value = strippingEffort(value)
        return reorderingClaude(value)
    }

    private static let directProviders: Set<String> = ["openai", "anthropic", "xai", "gemini", "deepseek", "mistral"]
    private static let effortSuffixes = ["-thinking", "-minimal", "-xhigh", "-medium", "-high", "-low", "-max"]

    private static func mix(from totals: UsageTotals) -> ModelPrice.Mix? {
        let total = totals[.tokens] ?? 0
        let input = totals[.inputTokens] ?? 0
        let cacheRead = totals[.cacheReadTokens] ?? 0
        let cacheWrite = totals[.cacheWriteTokens] ?? 0
        let output = totals[.outputTokens] ?? 0
        let split = input + cacheRead + cacheWrite + output
        guard split > 0 else { return nil }
        return ModelPrice.Mix(
            input: input, cacheRead: cacheRead, cacheWrite: cacheWrite, output: output, other: max(0, total - split)
        )
    }

    private static func number(_ value: Any?) -> Double? {
        guard let number = value as? NSNumber else { return nil }
        return number.doubleValue
    }

    private static func strippingEffort(_ value: String) -> String {
        var result = value
        var changed = true
        while changed {
            changed = false
            for suffix in effortSuffixes where result.hasSuffix(suffix) {
                result = String(result.dropLast(suffix.count))
                changed = true
                break
            }
        }
        return result
    }

    private static func strippingDate(_ value: String) -> String {
        var result = value
        if let at = result.firstIndex(of: "@") { result = String(result[..<at]) }
        let parts = result.split(separator: "-")
        guard parts.count >= 2 else { return result }
        if let last = parts.last, last.count == 8, last.allSatisfy(\.isNumber) {
            return parts.dropLast().joined(separator: "-")
        }
        if parts.count >= 4 {
            let year = parts[parts.count - 3], month = parts[parts.count - 2], day = parts[parts.count - 1]
            if year.count == 4, month.count == 2, day.count == 2,
               year.allSatisfy(\.isNumber), month.allSatisfy(\.isNumber), day.allSatisfy(\.isNumber) {
                return parts.dropLast(3).joined(separator: "-")
            }
        }
        return result
    }

    private static func reorderingClaude(_ value: String) -> String {
        let parts = value.split(separator: "-").map(String.init)
        guard parts.count >= 3, parts[0] == "claude" else { return value }
        guard let tierIndex = parts[1...].firstIndex(where: { ["opus", "sonnet", "haiku"].contains($0) }),
              tierIndex > 1
        else { return value }
        let version = parts[1..<tierIndex].joined(separator: "-").replacingOccurrences(of: ".", with: "-")
        guard !version.isEmpty else { return value }
        return (["claude", parts[tierIndex], version] + Array(parts[(tierIndex + 1)...])).joined(separator: "-")
    }
}
