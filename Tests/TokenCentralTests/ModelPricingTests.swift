import XCTest
@testable import TokenCentral

final class ModelPricingTests: XCTestCase {
    func testCursorClaudeNameMatchesTheAnthropicPrice() {
        let book = ModelPriceBook(prices: [
            "claude-opus-4-6": ModelPrice(input: 5, output: 25, cacheRead: 0.5, cacheWrite: 6.25)
        ])
        XCTAssertEqual(book.price(for: "claude-4.6-opus-high-thinking")?.input, 5)
        XCTAssertEqual(book.price(for: "claude-4.6-opus-high-thinking")?.output, 25)
    }

    func testDatedAndProviderPrefixedNamesMatch() {
        let book = ModelPriceBook(prices: [
            "anthropic/claude-sonnet-4-5": ModelPrice(input: 3, output: 15),
            "gpt-5": ModelPrice(input: 1.25, output: 10, cacheRead: 0.125)
        ])
        XCTAssertEqual(book.price(for: "claude-sonnet-4-5-20250929")?.input, 3)
        XCTAssertEqual(book.price(for: "openai/gpt-5")?.output, 10)
        XCTAssertNil(book.price(for: "composer-2"))
    }

    func testSplitTokensArePricedByKind() throws {
        let price = ModelPrice(input: 3, output: 15, cacheRead: 0.3, cacheWrite: 3.75)
        let totals = UsageTotals(values: [
            .tokens: 1_000_000, .inputTokens: 800_000, .cacheReadTokens: 100_000, .outputTokens: 100_000
        ])
        XCTAssertEqual(try XCTUnwrap(price.cost(of: totals)), 3.93, accuracy: 0.0001)
    }

    func testTotalOnlyTokensUseTheWindowsTokenMix() {
        let price = ModelPrice(input: 1.25, output: 10)
        let mix = ModelPrice.Mix(input: 750_000, cacheRead: 0, cacheWrite: 0, output: 250_000, other: 0)
        XCTAssertEqual(price.cost(ofTotalTokens: 1_000_000, mix: mix), 3.4375, accuracy: 0.0001)
    }

    func testUnknownModelsAreNotCountedAsFree() {
        let book = ModelPriceBook(prices: ["gpt-5": ModelPrice(input: 1.25, output: 10)])
        let day = UsageDay(
            totals: UsageTotals(values: [.tokens: 1_000]),
            byModel: ["composer-2": UsageTotals(values: [.tokens: 1_000])]
        )
        XCTAssertNil(book.estimatedCost(of: day))
    }

    func testLiteLLMTableKeepsOnlyDirectProviderChatModels() throws {
        let body = """
        {
          "gpt-5": {"mode": "chat", "litellm_provider": "openai", "input_cost_per_token": 0.00000125, "output_cost_per_token": 0.00001, "cache_read_input_token_cost": 0.000000125},
          "azure/gpt-5": {"mode": "chat", "litellm_provider": "azure", "input_cost_per_token": 0.000002, "output_cost_per_token": 0.00002},
          "text-embedding-3": {"mode": "embedding", "litellm_provider": "openai", "input_cost_per_token": 0.0000001, "output_cost_per_token": 0.0000001}
        }
        """
        let book = try XCTUnwrap(ModelPriceBook.parseLiteLLM(Data(body.utf8)))
        XCTAssertEqual(book.prices.count, 1)
        XCTAssertEqual(book.price(for: "gpt-5")?.input, 1.25)
        XCTAssertEqual(book.price(for: "gpt-5")?.cacheRead, 0.125)
    }
}
