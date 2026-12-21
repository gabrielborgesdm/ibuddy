#if DEBUG
    import IBuddyCore
    import IBuddyDesignSystem
    import IBuddyPluginSDK
    import SwiftUI

    enum NotePreviewSamples {
        static let longTitle = String(repeating: "A very long note title ", count: 5).prefix(80).description

        static func citation(_ title: String = "Trip plan", section: String? = "Plan > Day 2") -> NoteCitation {
            NoteCitation(
                id: "s1a", kind: .note, title: title, pluginID: "ibuddy.obsidian", sourceID: "vault-1",
                documentID: "trip.md", section: section)
        }

        static let blocks: [NoteBlock] = [
            .markdown(id: 0, "# Plan\n\nWe leave early and keep the first day free."),
            .markdown(id: 1, "## Day 2\n\n- Museum in the morning\n- Lunch near the harbour"),
            .table(
                id: 2,
                NoteTable(
                    header: (1...40).map { "Column \($0)" }, rows: [(1...40).map { "Cell \($0)" }])),
            .tasks(
                id: 3,
                [NoteTask(id: 0, text: "Book tickets", isDone: true), NoteTask(id: 1, text: "Pack", isDone: false)]),
        ]

        static let rtlBlocks: [NoteBlock] = [
            .markdown(id: 0, "# خطة الرحلة\n\nنغادر مبكرا ونترك اليوم الأول حرا."),
            .markdown(id: 1, "## اليوم الثاني\n\n- المتحف في الصباح\n- الغداء قرب الميناء"),
        ]

        @MainActor static func model(_ citation: NoteCitation, _ preview: SourcePreview) -> NotePreviewModel {
            NotePreviewModel(citation: citation, preview: preview)
        }
    }

    #Preview("Note") {
        let citation = NotePreviewSamples.citation()
        return NotePreviewSheet(
            model: NotePreviewSamples.model(
                citation,
                SourcePreview(
                    title: citation.title, location: citation.locationLabel,
                    content: .note(blocks: NotePreviewSamples.blocks, images: [], scrollTo: citation.section),
                    openInAppURL: URL(string: "obsidian://open?vault=Notes&file=trip")!)),
            openInApp: { _ in true }, onClose: {})
    }

    #Preview("Long title, Obsidian missing") {
        let citation = NotePreviewSamples.citation(NotePreviewSamples.longTitle)
        return NotePreviewSheet(
            model: NotePreviewSamples.model(
                citation,
                SourcePreview(
                    title: citation.title, content: .note(blocks: NotePreviewSamples.blocks, images: [], scrollTo: nil),
                    openInAppURL: URL(string: "obsidian://open?vault=Notes&file=trip")!)),
            openInApp: { _ in false }, onClose: {})
    }

    #Preview("Right to left, dark, largest text") {
        let citation = NotePreviewSamples.citation("خطة الرحلة", section: "اليوم الثاني")
        return NotePreviewSheet(
            model: NotePreviewSamples.model(
                citation,
                SourcePreview(
                    title: citation.title, location: citation.locationLabel,
                    content: .note(blocks: NotePreviewSamples.rtlBlocks, images: [], scrollTo: citation.section))),
            openInApp: { _ in false }, onClose: {}
        )
        .environment(\.layoutDirection, .rightToLeft)
        .environment(\.dynamicTypeSize, .accessibility5)
        .preferredColorScheme(.dark)
    }

    #Preview("Loading") {
        NotePreviewSheet(
            model: NotePreviewModel(citation: NotePreviewSamples.citation(), previewer: NeverPreviewer()),
            openInApp: { _ in false }, onClose: {})
    }

    #Preview("No longer available") {
        let citation = NotePreviewSamples.citation()
        return NotePreviewSheet(
            model: NotePreviewSamples.model(citation, SourcePreview(title: citation.title, content: .unavailable)),
            openInApp: { _ in false }, onClose: {})
    }

    #Preview("Access lost") {
        let citation = NotePreviewSamples.citation()
        return NotePreviewSheet(
            model: NotePreviewSamples.model(
                citation, SourcePreview(title: citation.title, content: .accessLost(folderName: "Personal"))),
            openInApp: { _ in false }, onClose: {})
    }

    /// A previewer that never answers, to show the loading state.
    private struct NeverPreviewer: NotePreviewing {
        func preview(of citation: NoteCitation) async -> SourcePreview {
            try? await Task.sleep(for: .seconds(3600))
            return SourcePreview(title: citation.title, content: .unavailable)
        }
    }
#endif
