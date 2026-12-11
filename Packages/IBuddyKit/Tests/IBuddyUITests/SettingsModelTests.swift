import Foundation
import IBuddyAgent
import IBuddyCore
import IBuddyServices
import IBuddyTestSupport
import Testing

@testable import IBuddyUI

@Suite("ConfirmationSheetPresenter")
@MainActor
struct ConfirmationSheetPresenterTests {
    private func request(_ summary: String) -> ConfirmationRequest {
        ConfirmationRequest(toolID: ToolID(pluginID: "p", toolName: "t"), summary: summary, allowsAlwaysAllow: true)
    }

    @Test("a confirmation shows until the user answers it")
    func showsUntilAnswered() async {
        let presenter = ConfirmationSheetPresenter()
        let asked = Task { await presenter.confirm(request("Add milk?")) }

        #expect(await eventually { presenter.pending?.request.summary == "Add milk?" })
        presenter.answer(.approve(alwaysAllow: true))

        #expect(await asked.value == .approve(alwaysAllow: true))
        #expect(presenter.pending == nil)
    }

    @Test("confirmations are shown one at a time, in order")
    func oneAtATime() async {
        let presenter = ConfirmationSheetPresenter()
        let first = Task { await presenter.confirm(request("first")) }
        #expect(await eventually { presenter.pending?.request.summary == "first" })
        let second = Task { await presenter.confirm(request("second")) }
        try? await Task.sleep(for: .milliseconds(20))
        #expect(presenter.pending?.request.summary == "first", "The second waits its turn")

        presenter.answer(.deny)
        #expect(await first.value == .deny)
        #expect(await eventually { presenter.pending?.request.summary == "second" })
        presenter.answer(.approve(alwaysAllow: false))
        #expect(await second.value == .approve(alwaysAllow: false))
    }

    @Test("when the turn goes away the confirmation is dismissed")
    func dismissedWhenCancelled() async {
        let presenter = ConfirmationSheetPresenter()
        let asked = Task { await presenter.confirm(request("Add milk?")) }
        #expect(await eventually { presenter.pending != nil })

        asked.cancel()

        #expect(await asked.value == .dismissed)
        #expect(await eventually { presenter.pending == nil })
    }

    @Test("answering with nothing showing does nothing")
    func answerWithNothingShowing() {
        let presenter = ConfirmationSheetPresenter()
        presenter.answer(.deny)
        #expect(presenter.pending == nil)
    }
}

@Suite("Settings models")
@MainActor
struct SettingsModelTests {
    private func defaults() throws -> UserDefaults {
        let suite = "settings-tests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        return defaults
    }

    @Test("an unavailable on-device model shows the reason")
    func providersShowReasons() async throws {
        let preferences = UserPreferences(defaults: try defaults())
        let model = ProvidersSettingsModel(
            statuses: {
                [
                    ProviderStatus(
                        id: "apple", displayName: "On-device", isOnDevice: true,
                        availability: .unavailable(.turnedOffByUser)),
                    ProviderStatus(id: "other", displayName: "Other", isOnDevice: false, availability: .available),
                ]
            }, preferences: preferences)

        await model.refresh()

        let onDevice = try #require(model.rows.first)
        #expect(!onDevice.isAvailable)
        #expect(onDevice.unavailableReason == userMessage(for: ProviderError.unavailable(.turnedOffByUser)))
        #expect(model.rows.last?.unavailableReason == nil)
        #expect(model.rows.map(\.isOnDevice) == [true, false])
    }

    @Test("the routing mode and the default provider are saved")
    func routingChoicesAreSaved() async throws {
        let preferences = UserPreferences(defaults: try defaults())
        let model = ProvidersSettingsModel(statuses: { [] }, preferences: preferences)

        model.routingMode = .onDeviceOnly
        model.defaultProviderID = "apple"

        #expect(preferences.routingMode == .onDeviceOnly)
        #expect(preferences.defaultProviderID == "apple")
    }

    @Test("the model starts from what is saved")
    func startsFromSaved() async throws {
        let preferences = UserPreferences(defaults: try defaults())
        preferences.routingMode = .userDefault
        let model = ProvidersSettingsModel(statuses: { [] }, preferences: preferences)
        #expect(model.routingMode == .userDefault)
    }

    @Test("profile facts and cloud consent are saved")
    func memoryIsSaved() async throws {
        let defaults = try defaults()
        let memory = UserMemory(defaults: defaults)
        let preferences = UserPreferences(defaults: defaults)
        let model = MemorySettingsModel(memory: memory, preferences: preferences)

        model.name = " Ana "
        model.homeCity = "Faro"
        model.allowsCloud = false

        #expect(memory.profile == UserProfile(name: "Ana", homeCity: "Faro"))
        #expect(!preferences.memoryCloudConsent)

        model.name = ""
        #expect(memory.profile.name == nil, "A blank name clears it")
        #expect(MemorySettingsModel(memory: memory, preferences: preferences).homeCity == "Faro")
    }
}
