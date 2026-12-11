internal import Foundation
public import SwiftData

/// Reads and creates projects.
@ModelActor
public actor ProjectStore {
    /// Every project, "General" first, then by name.
    public func allProjects() throws -> [Project] {
        let records = try modelContext.fetch(FetchDescriptor<ProjectRecord>())
        return records.sorted { lhs, rhs in
            if lhs.id == Project.generalID { return true }
            if rhs.id == Project.generalID { return false }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }.map {
            Project(id: $0.id, name: $0.name, createdAt: $0.createdAt, conversationCount: $0.conversations.count)
        }
    }
}
