import IBuddyPluginCalendar
import Testing

@Suite("IBuddyPluginCalendar")
struct ModuleTests {
    @Test("module links")
    func moduleLinks() {
        #expect(CalendarPlugin.manifest.id == "ibuddy.calendar")
    }
}
