// Writes the generated part of the synthetic fixture vault: the PDFs, the pictures, and the notes that are too long
// or too fiddly to write by hand (a 500-line code block, a 40-column table, CRLF line endings, an 80-character
// title). Everything in the vault is invented. Run it from the repository root:
//
//   swift scripts/fixture-vault/make-fixture-vault.swift Evals/fixtures/vault
//
// The hand-written notes live next to its output and are not touched.

import CoreGraphics
import CoreText
import Foundation
import ImageIO
import UniformTypeIdentifiers

guard CommandLine.arguments.count == 2 else {
    FileHandle.standardError.write(Data("usage: make-fixture-vault.swift <vault folder>\n".utf8))
    exit(2)
}
let root = URL(fileURLWithPath: CommandLine.arguments[1])
let manager = FileManager.default

func write(_ text: String, to path: String) throws {
    let url = root.appending(path: path)
    try manager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data(text.utf8).write(to: url)
}

// MARK: Notes

try write(
    """
    # Garden Sensor

    A small project to log soil moisture on the balcony. The firmware below is a made-up sketch.

    ## Firmware

    ```python
    \((1...500).map { "reading_\(String(format: "%03d", $0)) = sensor.read(channel=\($0 % 4))  # line \($0)" }.joined(separator: "\n"))
    ```

    ## Parts

    - A soil moisture probe
    - A small board with Wi-Fi
    - A cardboard tube as a rain shield
    """, to: "Projects/Garden Sensor.md")

let columns = (1...40).map { "Column \($0)" }
let rows = (1...6).map { row in (1...40).map { "r\(row)c\($0)" } }
try write(
    """
    # Wide Table

    A table with forty columns, to see how a card copes with one.

    | \(columns.joined(separator: " | ")) |
    | \(columns.map { _ in "---" }.joined(separator: " | ")) |
    \(rows.map { "| " + $0.joined(separator: " | ") + " |" }.joined(separator: "\n"))
    """, to: "Projects/Wide Table.md")

let longTitle = "The extremely long note title that keeps going on for exactly eighty characters."
precondition(longTitle.count == 80, "the long title has \(longTitle.count) characters")
try write(
    "# \(longTitle)\n\nThis note has a title of eighty characters. Its only secret is the word quokka.\n",
    to: "Reference/\(longTitle).md")

// A note with Windows line endings.
try write(
    [
        "# Windows Note", "", "This note was written with CRLF line endings.", "", "## Chores", "",
        "- [ ] Take the glass to the bank", "- [x] Fold the laundry", "",
    ].joined(separator: "\r\n"),
    to: "Daily/2026-03-15.md")

// MARK: Pictures

func bitmap(width: Int, height: Int, draw: (CGContext) -> Void) -> CGImage? {
    guard
        let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
    else { return nil }
    context.setFillColor(CGColor(gray: 1, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    draw(context)
    return context.makeImage()
}

func text(_ string: String, at point: CGPoint, size: CGFloat, in context: CGContext) {
    let font = CTFontCreateWithName("Helvetica-Bold" as CFString, size, nil)
    let attributes: [CFString: Any] = [kCTFontAttributeName: font, kCTForegroundColorFromContextAttributeName: true]
    let line = CTLineCreateWithAttributedString(
        CFAttributedStringCreate(nil, string as CFString, attributes as CFDictionary))
    context.setFillColor(CGColor(gray: 0, alpha: 1))
    context.textPosition = point
    CTLineDraw(line, context)
}

func png(_ image: CGImage, to path: String) throws {
    let url = root.appending(path: path)
    try manager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    guard let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)
    else { throw CocoaError(.fileWriteUnknown) }
    CGImageDestinationAddImage(destination, image, nil)
    guard CGImageDestinationFinalize(destination) else { throw CocoaError(.fileWriteUnknown) }
}

/// The picture a drawing produced, or an error when there is none.
func drawn(_ image: CGImage?) throws -> CGImage {
    guard let image else { throw CocoaError(.fileWriteUnknown) }
    return image
}

let whiteboard = bitmap(width: 900, height: 500) { context in
    text("Q2 PLAN", at: CGPoint(x: 60, y: 380), size: 64, in: context)
    text("Ship the beta in May", at: CGPoint(x: 60, y: 280), size: 48, in: context)
    text("Owner: Marta", at: CGPoint(x: 60, y: 190), size: 48, in: context)
    text("Budget: 4200", at: CGPoint(x: 60, y: 100), size: 48, in: context)
}
try png(drawn(whiteboard), to: "Attachments/whiteboard.png")

let sketch = bitmap(width: 800, height: 500) { context in
    context.setStrokeColor(CGColor(gray: 0, alpha: 1))
    context.setLineWidth(4)
    for (index, name) in ["Tomatoes", "Basil", "Mint"].enumerated() {
        let box = CGRect(x: 40 + index * 250, y: 150, width: 220, height: 200)
        context.stroke(box)
        text(name, at: CGPoint(x: box.minX + 20, y: box.midY - 12), size: 36, in: context)
    }
}
try png(drawn(sketch), to: "Attachments/sketch.png")

// MARK: PDFs

func pdf(to path: String, pages: [(CGContext, CGRect) -> Void]) throws {
    let url = root.appending(path: path)
    var box = CGRect(x: 0, y: 0, width: 612, height: 792)
    guard let context = CGContext(url as CFURL, mediaBox: &box, nil) else { throw CocoaError(.fileWriteUnknown) }
    for page in pages {
        context.beginPDFPage(nil)
        page(context, box)
        context.endPDFPage()
    }
    context.closePDF()
}

func page(_ lines: [String]) -> (CGContext, CGRect) -> Void {
    { context, box in
        for (index, line) in lines.enumerated() {
            text(line, at: CGPoint(x: 60, y: box.height - 100 - CGFloat(index) * 40), size: 22, in: context)
        }
    }
}

try pdf(
    to: "Attachments/receipt.pdf",
    pages: [
        page([
            "HARBOUR HOME STORE", "Receipt for order 48213", "Date: 2026-02-02", "Item: Copper kettle", "Total: 39.90",
        ]),
        page([
            "WARRANTY TERMS", "The kettle is covered for two years.", "Keep this receipt as proof of purchase.",
            "Claim code: KT-7719-ZX",
        ]),
        page(["RETURNS", "Unused items may be returned within 30 days.", "Refunds go to the original payment method."]),
    ])

// A scanned letter: the page is a picture, so the PDF has no text layer.
let letter = bitmap(width: 1224, height: 1584) { context in
    let lines = [
        "Dear tenant,", "the heating inspection is on 9 April", "between 10 and 12 in the morning.",
        "Signed, the landlord office",
    ]
    for (index, line) in lines.enumerated() {
        text(line, at: CGPoint(x: 100, y: 1400 - CGFloat(index) * 110), size: 64, in: context)
    }
}
let letterImage = try drawn(letter)
try pdf(
    to: "Attachments/scanned-letter.pdf",
    pages: [{ context, box in context.draw(letterImage, in: box) }])

print("Wrote the generated notes, pictures and PDFs to \(root.path)")
