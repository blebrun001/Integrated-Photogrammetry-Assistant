import SwiftUI
import PDFKit
import CoreText

enum MarkerSheet {
    // ISO Micro QR M1, numeric payload 1. The measured side excludes the quiet zone.
    static let rows = ["11111110101","10000010100","10111010011","10111010100","10111010011","10000010000","11111110011","00000000101","11000100011","01011111101","11111111011"]
    static func pdf(sideCM: Double) -> Data {
        let output = NSMutableData()
        var page = CGRect(x: 0, y: 0, width: 210 * 72 / 25.4, height: 297 * 72 / 25.4)
        guard let consumer = CGDataConsumer(data: output), let ctx = CGContext(consumer: consumer, mediaBox: &page, nil) else { return Data() }
        ctx.beginPDFPage(nil)
        ctx.setFillColor(CGColor.white)
        ctx.fill(page)
        ctx.setFillColor(CGColor.black)
        let side = sideCM * 72 / 2.54
        let module = side / Double(rows.count)
        // Reserve a margin for the gauge and caption even for the 3 cm sheet.
        let margin = 5 * 72.0 / 25.4
        for y in 0..<5 {
            for x in 0..<4 {
                let origin = CGPoint(x: (Double(x)+0.5)*page.width/4-side/2, y: margin + (Double(y)+0.5)*(page.height-2*margin)/5-side/2)
                for (r, row) in rows.enumerated() {
                    for (c, bit) in row.enumerated() where bit == "1" {
                        ctx.fill(CGRect(x: origin.x+Double(c)*module, y: origin.y+Double(10-r)*module, width: module, height: module))
                    }
                }
            }
        }
        // A 10 cm gauge stays outside the quiet zones of all twenty markers.
        let cm = 72.0 / 2.54
        let start = page.midX - 5 * cm
        let y = page.height - 27
        ctx.setStrokeColor(CGColor.black)
        ctx.setLineWidth(0.5)
        ctx.move(to: CGPoint(x: start, y: y))
        ctx.addLine(to: CGPoint(x: start + 10 * cm, y: y))
        for tick in 0...10 {
            let x = start + Double(tick) * cm
            ctx.move(to: CGPoint(x: x, y: y - 3))
            ctx.addLine(to: CGPoint(x: x, y: y + 3))
        }
        ctx.strokePath()
        func label(_ text: String, x: CGFloat, y: CGFloat) {
            let string = NSAttributedString(string: text, attributes: [.font: NSFont.systemFont(ofSize: 9), .foregroundColor: NSColor.black])
            ctx.textPosition = CGPoint(x: x, y: y)
            CTLineDraw(CTLineCreateWithAttributedString(string), ctx)
        }
        label("10 cm", x: start + 10 * cm + 8, y: y - 3)
        label("IPA   ·   Micro QR   ·   \(sideCM.formatted()) cm   ·   A4   ·   100 %", x: 28, y: 22)
        ctx.endPDFPage()
        ctx.closePDF()
        return output as Data
    }
}

struct MarkerSheetView: View {
    @EnvironmentObject private var scale: AutoScaleViewModel
    private var side: Double { scale.sheetSide }
    @State private var error = ""
    var body: some View {
        Form {
            Picker("Marker side (cm)", selection: $scale.sheetSide) {
                ForEach(scale.markerOptions.filter { !$0.isCustom }) { option in
                    Text("\(option.sideLengthCentimeters.formatted()) cm").tag(option.sideLengthCentimeters)
                }
            }
            Text("Print on A4 at 100%. Disable fit to page. Measure the printed symbol before capture.")
            if let page = PDFDocument(data: MarkerSheet.pdf(sideCM: side))?.page(at: 0) {
                Image(nsImage: page.thumbnail(of: CGSize(width: 440, height: 622), for: .mediaBox))
                    .resizable().scaledToFit().frame(height: 275)
                    .accessibilityLabel("Print QR markers")
            }
            HStack {
                Button("Export PDF…") {
                    let panel = NSSavePanel()
                    panel.allowedContentTypes = [.pdf]
                    panel.nameFieldStringValue = "IPA-MicroQR-\(side)cm.pdf"
                    if panel.runModal() == .OK, let url = panel.url {
                        do {
                            try MarkerSheet.pdf(sideCM: side).write(to: url, options: .atomic)
                            scale.sheetSide = side
                            error = ""
                        }
                        catch { self.error = error.localizedDescription }
                    }
                }
                .accessibilityIdentifier("markers.export")
                Button("Print…") {
                    let document = PDFDocument(data: MarkerSheet.pdf(sideCM: side))
                    let settings = NSPrintInfo.shared.copy() as! NSPrintInfo
                    settings.paperSize = NSSize(width: 210 * 72 / 25.4, height: 297 * 72 / 25.4)
                    settings.scalingFactor = 1
                    if document?.printOperation(for: settings, scalingMode: .pageScaleNone, autoRotate: false)?.run() == true {
                        scale.sheetSide = side
                    }
                }
            }
            Text(error)
        }.padding()
    }
}
