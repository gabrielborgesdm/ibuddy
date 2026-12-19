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
