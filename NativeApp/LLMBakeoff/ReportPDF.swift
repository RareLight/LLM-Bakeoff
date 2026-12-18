import AppKit

/// Draw only run-level metrics. Report questions, notes, answers and images stay in the app.
@MainActor
enum ReportPDF {
    static func data(for report: NativeReport) throws -> Data {
        let output = NSMutableData()
        var page = CGRect(x: 0, y: 0, width: 612, height: 792)
        guard let consumer = CGDataConsumer(data: output),
              let context = CGContext(consumer: consumer, mediaBox: &page, nil) else {
            throw CatalogError.invalid("Could not create the summary PDF.")
        }
        let ink = NSColor(srgbRed: 0.08, green: 0.16, blue: 0.25, alpha: 1)
        let muted = NSColor(srgbRed: 0.28, green: 0.35, blue: 0.42, alpha: 1)
        let accent = NSColor(srgbRed: 0.02, green: 0.39, blue: 0.39, alpha: 1)
        let wash = NSColor(srgbRed: 0.92, green: 0.96, blue: 0.96, alpha: 1)
        var y: CGFloat = 0
        var number = 0

        func text(_ string: String, _ x: CGFloat, _ top: CGFloat, _ width: CGFloat,
                  size: CGFloat = 10, bold: Bool = false, color: NSColor? = nil, right: Bool = false,
                  measure: Bool = false) -> CGFloat {
            let style = NSMutableParagraphStyle()
            style.alignment = right ? .right : .left
            style.lineBreakMode = .byWordWrapping
            let font = NSFont.monospacedDigitSystemFont(ofSize: size, weight: bold ? .semibold : .regular)
            let value = NSAttributedString(string: string, attributes: [
                .font: font, .foregroundColor: color ?? ink, .paragraphStyle: style
            ])
            let height = ceil(value.boundingRect(with: CGSize(width: width, height: .greatestFiniteMagnitude),
                                                 options: [.usesLineFragmentOrigin, .usesFontLeading]).height)
            if !measure {
                value.draw(with: CGRect(x: x, y: top, width: width, height: page.height - top),
                           options: [.usesLineFragmentOrigin, .usesFontLeading])
            }
            return height
        }

        func band(_ top: CGFloat, _ height: CGFloat, _ color: NSColor) {
            context.setFillColor(color.cgColor)
            context.fill(CGRect(x: 40, y: top, width: 532, height: height))
        }

        func beginPage() {
            if number > 0 { context.endPDFPage() }
            number += 1
            context.beginPDFPage(nil)
            context.translateBy(x: 0, y: page.height)
            context.scaleBy(x: 1, y: -1)
            NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
            _ = text("LLM BAKEOFF    /    EXECUTIVE SUMMARY", 40, 35, 330, bold: true, color: accent)
            _ = text(report.createdAt.formatted(date: .abbreviated, time: .shortened), 370, 35, 202, color: muted, right: true)
            band(54, 1, accent)
            band(741, 1, wash)
            _ = text("Run " + String(report.runID.prefix(90)), 40, 750, 440, size: 8, color: muted)
            _ = text("Page \(number)", 492, 750, 80, size: 8, color: muted, right: true)
            y = 72
        }

        func table(_ title: String, headings: [String], widths: [CGFloat], rows: [[String]]) {
            func row(_ cells: [String], header: Bool = false, measure: Bool = false) -> CGFloat {
                var x: CGFloat = 40
                var height: CGFloat = 0
                for (index, cell) in cells.enumerated() {
                    let h = text(cell, x + 6, y + 6, widths[index] - 12, size: header ? 9 : 10,
                                 bold: header || index == 1, color: header ? muted : (index == 1 ? accent : ink),
                                 right: index > 0, measure: measure)
                    height = max(height, h)
                    x += widths[index]
                }
                return height + 12
            }
            func heading() {
                y += text(title, 40, y, 532, size: 15, bold: true) + 8
                band(y, row(headings, header: true, measure: true), wash)
                y += row(headings, header: true)
            }
            for (index, cells) in rows.enumerated() {
                let height = row(cells, measure: true)
                if y + height + (index == 0 ? 56 : 0) > 720 {
                    beginPage()
                    heading()
                } else if index == 0 { heading() }
                y += row(cells)
                band(y, 0.75, wash)
            }
            y += 20
        }

        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        beginPage()
        y += text(report.isVision ? "Vision results" : "Benchmark results", 40, y, 532, size: 25, bold: true) + 6
        y += text("\(reportCount(report.questionCount, "question"))     /     \(reportCount(report.models.count, "model"))     /     \(report.isVision ? "Local scoring" : "Imported scores")",
                  40, y, 532, size: 11, color: muted) + 16
        y += text(report.overview, 40, y, 532, size: 13, bold: true) + 20
        func decimal(_ value: Double) -> String { String(format: "%.1f", value) }
        table("Model comparison", headings: ["Model", "Combined", "Scored", "Skipped", "Time (s)", "Tokens/s"],
              widths: [200, 78, 58, 60, 64, 72], rows: report.models.map { model in
            [model.id, decimal(model.combinedPercent) + "%", "\(model.scored)", "\(model.skipped)",
             model.medianResponseTime.map(decimal) ?? "—", model.medianWallRate.map(decimal) ?? "—"]
        })
        let groups = ReportSlice.grouped(report.questions, byCategory: false)
        table(report.isVision ? "Category results" : "Question group results",
              headings: ["Group", "Top score", "Questions", "Highest scoring model"],
              widths: [184, 76, 72, 200], rows: groups.map { group in
            let scores = group.scores.compactMapValues(\.percent)
            guard let high = scores.values.max(), group.scores.values.contains(where: { $0.skipped < group.questions.count }) else {
                return [group.title, "—", "\(group.questions.count)", "All skipped"]
            }
            let leaders = scores.filter { $0.value == high }.keys
            return [group.title, decimal(high) + "%", "\(group.questions.count)",
                    leaders.count == 1 ? (leaders.first ?? "—") : "\(leaders.count) tied"]
        })
        var notes = [report.scoringDescription]
        if report.rankingVersion != nil {
            notes.append("Groups show raw point percentages. " + RankingPolicy.explanation)
        }
        notes.append("Time and tokens/s are medians from fresh, normally completed responses. A dash means timing was unavailable. Results apply to this sample. Small differences may change across runs.")
        let noteHeight = notes.reduce(CGFloat(0)) { $0 + text($1, 40, 0, 532, measure: true) + 8 }
        if y + 28 + noteHeight > 728 { beginPage() }
        y += text("Reading the results", 40, y, 532, size: 15, bold: true) + 8
        for note in notes { y += text(note, 40, y, 532, color: muted) + 8 }
        context.endPDFPage()
        context.closePDF()
        return output as Data
    }
}
