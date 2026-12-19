import Testing

@testable import IBuddyAgent

@Suite("Turn control")
struct TurnControlTests {
    @Test("a response that starts reading after the time budget ran out is stopped at once")
    func readingAfterTheDeadlineIsStopped() {
        let control = TurnControl()
        // The deadline passes while the request is still being prepared, before anything is read.
        control.expire()

        let reading = Task<Void, any Error> { try await Task.sleep(for: .seconds(600)) }
        control.setReading(reading)

        #expect(reading.isCancelled, "Otherwise the turn waits for the whole response")
        reading.cancel()
    }
}
