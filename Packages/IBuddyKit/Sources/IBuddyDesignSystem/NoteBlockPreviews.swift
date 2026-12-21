#if DEBUG
    import ImageIO
    import SwiftUI
    import UniformTypeIdentifiers

    /// Made-up note content for previews and snapshots.
    ///
    /// None of it comes from a real note.
    enum NoteBlockSamples {
        static let longTitle = String(repeating: "A very long note title ", count: 4).trimmingCharacters(
            in: .whitespaces
        )
        .prefix(80).description

        static func table(columns: Int, rows: Int) -> NoteTable {
            NoteTable(
                header: (1...columns).map { "Column \($0)" },
                rows: (1...rows).map { row in (1...columns).map { "r\(row)c\($0)" } }.prefix(20).map { $0 },
                totalRows: rows)
        }

        static var code: NoteCode {
            NoteCode(
                language: "swift", lines: (1...40).map { "let value\($0) = \($0) // line \($0)" }, totalLines: 500)
        }

        static let tasks = [
            NoteTask(id: 0, text: "Pack the passport", isDone: true),
            NoteTask(id: 1, text: "Buy a charger", isDone: false),
        ]

        static let images = (1...8).map {
            VaultImage(id: "Files/picture\($0).png", name: "picture\($0).png", noteTitle: "Visa")
        }

        /// A flat colour as PNG, so previews have pictures with no files.
        static let loader = IBImageLoader { id in
            let shade = Double(abs(id.hashValue) % 100) / 100
            guard
                let context = CGContext(
                    data: nil, width: 120, height: 120, bitsPerComponent: 8, bytesPerRow: 0,
                    space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
            else { return nil }
            context.setFillColor(CGColor(red: shade, green: 0.55, blue: 1 - shade, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: 120, height: 120))
            guard let image = context.makeImage() else { return nil }
            let output = NSMutableData()
            guard
                let destination = CGImageDestinationCreateWithData(
                    output, UTType.png.identifier as CFString, 1, nil)
            else { return nil }
            CGImageDestinationAddImage(destination, image, nil)
            return CGImageDestinationFinalize(destination) ? output as Data : nil
        }
    }

    #Preview("Note card: blocks") {
        ScrollView {
            NoteBlockCard(
                NoteCardContent(
                    title: "Lisbon trip", location: "Budget",
                    blocks: [
                        .markdown(id: 0, "The **return flight** is on 14 March.\n\n> Needs a visa photo"),
                        .table(id: 1, NoteBlockSamples.table(columns: 3, rows: 4)),
                        .tasks(id: 2, NoteBlockSamples.tasks),
                    ], sourceID: "s1")
            )
            .padding()
        }
    }

    #Preview("Note card: 40-column table, 500-line code, long title") {
        ScrollView {
            NoteBlockCard(
                NoteCardContent(
                    title: NoteBlockSamples.longTitle, location: "Reference",
                    blocks: [
                        .table(id: 0, NoteBlockSamples.table(columns: 40, rows: 30)),
                        .code(id: 1, NoteBlockSamples.code),
                    ], sourceID: "s1")
            )
            .padding()
        }
    }

    #Preview("Note card: eight pictures, sent to ChatGPT") {
        ScrollView {
            NoteBlockCard(
                NoteCardContent(title: "Visa", images: NoteBlockSamples.images, sentTo: "ChatGPT (OpenAI)"),
                imageLoader: NoteBlockSamples.loader
            )
            .padding()
        }
    }

    #Preview("Note card: largest text size, dark", traits: .fixedLayout(width: 390, height: 900)) {
        NoteBlockCard(
            NoteCardContent(
                title: "Lisbon trip",
                blocks: [
                    .tasks(id: 0, NoteBlockSamples.tasks), .table(id: 1, NoteBlockSamples.table(columns: 4, rows: 3)),
                ])
        )
        .padding()
        .dynamicTypeSize(.accessibility3)
        .preferredColorScheme(.dark)
    }
#endif
