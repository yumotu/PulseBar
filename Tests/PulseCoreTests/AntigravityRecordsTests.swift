import Foundation
import Testing
@testable import PulseCore

struct AntigravityRecordsTests {
    private func varint(_ value: UInt64) -> [UInt8] {
        var bytes: [UInt8] = []
        var rest = value
        repeat {
            bytes.append(UInt8(rest & 0x7F) | (rest >= 0x80 ? 0x80 : 0))
            rest >>= 7
        } while rest > 0
        return bytes
    }

    private func field(_ number: Int, varint value: UInt64) -> [UInt8] {
        varint(UInt64(number) << 3) + self.varint(value)
    }

    private func field(_ number: Int, message: [UInt8]) -> [UInt8] {
        varint(UInt64(number) << 3 | 2) + varint(UInt64(message.count)) + message
    }

    private func instant(_ seconds: UInt64, _ nanos: UInt64) -> [UInt8] {
        field(1, varint: seconds) + field(2, varint: nanos)
    }

    /// The shape of one `step_payload`, with the generated text standing in as three bytes.
    private func step(type: Int = 15, model: Int = 1527, input: Int = 2980, output: Int = 826, cache: Int? = 33789,
                      start: UInt64 = 1_796_369_316, first: (UInt64, UInt64)? = (1_796_369_319, 807_164_000),
                      end: (UInt64, UInt64)? = (1_796_369_323, 981_861_000)) -> Data {
        var usage = field(1, varint: UInt64(model)) + field(2, varint: UInt64(input)) + field(3, varint: UInt64(output))
        if let cache { usage += field(5, varint: UInt64(cache)) }
        var request = field(1, message: instant(start, 502_129_000))
        if let first { request += field(6, message: instant(first.0, first.1)) }
        if let end { request += field(7, message: instant(end.0, end.1)) }
        request += field(9, message: usage)
        return Data(field(1, varint: UInt64(type)) + field(4, varint: 3) + field(5, message: request)
            + field(20, message: [1, 2, 3]))
    }

    @Test func aModelRequestStepIsRead() throws {
        let request = try #require(AntigravityRecords.request(index: 627, stepPayload: step()))
        #expect(request.index == 627)
        #expect(request.modelID == 1527)
        #expect(abs(request.startedAt.timeIntervalSince1970 - 1_796_369_316.502129) < 1e-6)
        #expect(request.inputTokens == 2980)
        #expect(request.outputTokens == 826)
        #expect(request.cacheReadTokens == 33789)
        // 3.305035 s to the first token and 7.479732 s to the last one, both rounded down.
        #expect(request.firstTokenMs == 3305)
        #expect(request.totalMs == 7479)
    }

    @Test func aRequestKeepsWhateverMomentsItHas() throws {
        let noFirst = try #require(AntigravityRecords.request(index: 1, stepPayload: step(first: nil)))
        #expect(noFirst.firstTokenMs == nil)
        #expect(noFirst.totalMs == 7479)
        let noEnd = try #require(AntigravityRecords.request(index: 2, stepPayload: step(end: nil)))
        #expect(noEnd.firstTokenMs == 3305)
        #expect(noEnd.totalMs == nil)
        let uncached = try #require(AntigravityRecords.request(index: 3, stepPayload: step(cache: nil)))
        #expect(uncached.cacheReadTokens == 0)
    }

    @Test func otherStepsAndEmptyUsageAreNotRequests() {
        #expect(AntigravityRecords.request(index: 1, stepPayload: step(type: 14)) == nil)
        #expect(AntigravityRecords.request(index: 1, stepPayload: step(input: 0, output: 0, cache: nil)) == nil)
        #expect(AntigravityRecords.request(index: 1, stepPayload: Data()) == nil)
        #expect(AntigravityRecords.request(index: 1, stepPayload: Data([0xFF])) == nil)
    }

    @Test func aModelNumberNamesAModelOrSaysItsNumber() {
        #expect(AntigravityRecords.modelName(1532) == "gemini-4-neon-high")
        #expect(AntigravityRecords.modelName(9999) == "模型 #9999")
        #expect(Set(AntigravityRecords.modelNames.values).count == AntigravityRecords.modelNames.count)
        // The tiered variants have no published price, so they are named as unpriced rather than priced as their base model.
        #expect(AntigravityRecords.modelNames.values.allSatisfy { ModelPricing.rateCard(for: $0) != nil || $0.contains("-tiered-") })
        let named = AntigravityRecords.naming([ConversationRecord(app: .antigravity, id: "1", model: "模型 #1530", at: Date(),
                                                                 inputTokens: 1, outputTokens: 1, cacheReadTokens: 0, session: "s")])
        #expect(named.first?.model == "gemini-4-hydrogen-tiered-high")
    }
}
