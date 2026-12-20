import XCTest

/// Audit findings every UI test suite lets through.
///
/// Each was checked by hand. Anything else still fails the audit.
enum AuditExemption {
    /// The labels of the navigation title's menu button.
    ///
    /// It reads "Apple Intelligence, Actions Menu" when the conversation is empty and "Apple Intelligence" once it
    /// has messages.
    private static let titleMenuLabels: Set = ["Apple Intelligence", "Apple Intelligence, Actions Menu"]

    /// The navigation title's menu button, which the system draws (`toolbarTitleMenu`) at the title's height.
    @MainActor
    static func isTitleMenuButton(_ issue: XCUIAccessibilityAuditIssue) -> Bool {
        guard issue.auditType == .hitRegion, let element = issue.element else { return false }
        return element.elementType == .button && titleMenuLabels.contains(element.label)
    }

    /// Contrast the audit says nearly passes, on colours checked by eye, for the elements labelled `labels`: the brand
    /// tint of the user's bubble, the system tint of a notice's action, and the system secondary colour of Copy,
    /// Share and a code block's label.
    @MainActor
    static func isCheckedNearPass(_ issue: XCUIAccessibilityAuditIssue, labels: Set<String>) -> Bool {
        guard issue.auditType == .contrast, issue.compactDescription == "Contrast nearly passed" else { return false }
        return labels.contains(issue.element?.label ?? "")
    }

    /// A contrast finding that nearly passes and names no element.
    ///
    /// The audit gives no element for text inside a control read as one element, such as a sent file chip's
    /// "PDF · 8 bytes". Checked on the screenshot of the conversation it is used on: the only text there below the
    /// threshold is in the system's secondary colour, like Copy and Share. A finding that fails outright still fails.
    @MainActor
    static func isUnnamedNearPass(_ issue: XCUIAccessibilityAuditIssue) -> Bool {
        issue.auditType == .contrast && issue.compactDescription == "Contrast nearly passed" && issue.element == nil
    }

    /// Message text that the audit says scales only partly: the user's bubble and a code block's text, by `labels`
    /// or, for a code block, by `prefixes`.
    ///
    /// The snapshots at the largest accessibility size (`newChatPiecesAtTheLargestTextSize`, `questionAndAnswerLayout`)
    /// show both grow with the text size.
    @MainActor
    static func isScalingMessageText(
        _ issue: XCUIAccessibilityAuditIssue, labels: Set<String>, prefixes: [String] = []
    ) -> Bool {
        guard issue.auditType == .dynamicType, let label = issue.element?.label else { return false }
        return labels.contains(label) || prefixes.contains { label.hasPrefix($0) }
    }
}

extension XCUIApplication {
    /// Whether the full-screen accessibility audits run: only when the runner has `IBUDDY_FULL_AUDITS=1`.
    ///
    /// They take minutes, depend on machine load and break on system drawing that isn't ours, so the per-change `app`
    /// gate leaves them out. The Simulator `app` gate (`scripts/gate.sh simulator`) runs them, before a release (ADR 0021). Each test still drives
    /// its screen, so the flow it audits is still checked.
    static var fullAuditsEnabled: Bool { ProcessInfo.processInfo.environment["IBUDDY_FULL_AUDITS"] == "1" }

    /// Runs `performAccessibilityAudit` when full audits are on, and does nothing otherwise.
    @MainActor
    func auditWhenEnabled(
        for types: XCUIAccessibilityAuditType = .all,
        _ issueHandler: ((XCUIAccessibilityAuditIssue) throws -> Bool)? = nil
    ) throws {
        guard Self.fullAuditsEnabled else { return }
        try performAccessibilityAudit(for: types, issueHandler)
    }
}
