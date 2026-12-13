import AppKit
import PDFKit

enum EntryReport {
    static func pdf(_ snapshot: [String: Any]) throws -> Data {
        guard let meets = snapshot["meets"] as? [Fields], let index = snapshot["meetIndex"] as? Int,
              meets.indices.contains(index), let club = snapshot["club"] as? [String: Any] else {
            throw EntryError("Не удалось подготовить протокол.")
        }
        let meet = meets[index]
        let sessions = snapshot["sessions"] as? [[String: Any]] ?? []
        let athletes = snapshot["athletes"] as? [[String: Any]] ?? []
        let relays = snapshot["relays"] as? [[String: Any]] ?? []
        let events = sessions.flatMap { $0["events"] as? [[String: Any]] ?? [] }
        let eventMap = Dictionary(uniqueKeysWithValues: events.compactMap { event in
            (event["eventid"] as? String).map { ($0, event) }
        })
        let swimmerMap = athletes.reduce(into: Fields()) { result, athlete in
            if let id = athlete["athleteid"] as? String {
                result[id] = [athlete["lastname"], athlete["firstname"]].compactMap { $0 as? String }.joined(separator: " ")
            }
        }

        let buffer = NSMutableData()
        var media = CGRect(x: 0, y: 0, width: 595, height: 842)
        guard let consumer = CGDataConsumer(data: buffer as CFMutableData),
              let context = CGContext(consumer: consumer, mediaBox: &media, nil) else {
            throw EntryError("Не удалось создать PDF.")
        }
        let textColor = NSColor(srgbRed: 0.07, green: 0.16, blue: 0.31, alpha: 1)
        let muted = NSColor(srgbRed: 0.25, green: 0.34, blue: 0.48, alpha: 1)
        let line = NSColor(srgbRed: 0.82, green: 0.87, blue: 0.94, alpha: 1)
        let width: CGFloat = 507
        var page = 0
        var cursor: CGFloat = 43

        func text(_ value: String, x: CGFloat, y: CGFloat, w: CGFloat, size: CGFloat = 10,
                  emphasis: Bool = false, secondary: Bool = false, draw: Bool = true) -> CGFloat {
            let paragraph = NSMutableParagraphStyle()
            paragraph.lineBreakMode = .byCharWrapping
            let string = NSAttributedString(string: value.isEmpty ? " " : value, attributes: [
                .font: NSFont.systemFont(ofSize: size, weight: emphasis ? .semibold : .regular),
                .foregroundColor: secondary ? muted : textColor, .paragraphStyle: paragraph
            ])
            let height = ceil(string.boundingRect(with: CGSize(width: w, height: 800),
                                                  options: [.usesLineFragmentOrigin, .usesFontLeading]).height)
            if draw {
                string.draw(with: CGRect(x: x, y: y, width: w, height: height + 2),
                            options: [.usesLineFragmentOrigin, .usesFontLeading])
            }
            return height
        }

        func rule(_ y: CGFloat) {
            context.setStrokeColor(line.cgColor)
            context.setLineWidth(0.7)
            context.move(to: CGPoint(x: 44, y: y))
            context.addLine(to: CGPoint(x: 551, y: y))
            context.strokePath()
        }
        func endPage() {
            if page == 0 { return }
            rule(787)
            _ = text("SwimEntry    /    Страница \(page)", x: 44, y: 801, w: width, size: 9, secondary: true)
            NSGraphicsContext.restoreGraphicsState()
            context.endPDFPage()
        }
        func startPage() {
            endPage()
            context.beginPDFPage(nil)
            context.translateBy(x: 0, y: media.height)
            context.scaleBy(x: 1, y: -1)
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
            page += 1
            cursor = 43
            cursor += text("Заявочный протокол", x: 44, y: cursor, w: width, size: 23, emphasis: true) + 10
            let name = String(meet["name", default: "Соревнования"].prefix(260))
            cursor += text(name, x: 44, y: cursor, w: width, size: 14, emphasis: true) + 6
            let firstDate = (sessions.first?["date"] as? String) ?? ""
            let caption = [club["name"] as? String ?? "", meet["city"] ?? "", firstDate].filter { !$0.isEmpty }.joined(separator: "  ·  ")
            cursor += text(String(caption.prefix(310)), x: 44, y: cursor, w: width, size: 11, secondary: true) + 12
            if let contact = club["contact"] as? Fields {
                let detail = ["name", "email", "phone"].map { contact[$0] ?? "" }.filter { !$0.isEmpty }.joined(separator: "  ·  ")
                if !detail.isEmpty {
                    cursor += text(String(detail.prefix(260)), x: 44, y: cursor, w: width, secondary: true) + 12
                }
            }
        }
        func row(_ fields: [String], header: Bool = false) {
            let columns: [CGFloat] = [193, 223, 91]
            let height = min(345, zip(fields, columns).map {
                text($0, x: 0, y: 0, w: $1 - 12, size: 10, emphasis: header, draw: false)
            }.max() ?? 12)
            if cursor + height + 14 > 775 { startPage() }
            var x: CGFloat = 44
            for (field, col) in zip(fields, columns) {
                _ = text(field, x: x, y: cursor, w: col - 12, size: 10, emphasis: header)
                x += col
            }
            cursor += height + 10
            rule(cursor - 4)
        }
        func eventLabel(_ id: String) -> String {
            guard let event = eventMap[id] else { return "ID \(id)" }
            let number = event["number"] as? String ?? ""
            let label = event["label"] as? String ?? ""
            return "№ " + number + " · " + label
        }

        startPage()
        row(["Участник / команда", "Дистанция", "Время"], header: true)
        for athlete in athletes {
            let name = [athlete["lastname"], athlete["firstname"]].compactMap { $0 as? String }.joined(separator: " ")
            let details = [athlete["birthdate"], athlete["level"]].compactMap { $0 as? String }.filter { !$0.isEmpty }.joined(separator: " · ")
            for entry in athlete["entries"] as? [Fields] ?? [] {
                row([String((name + "\n" + details).prefix(480)), String(eventLabel(entry["eventid"] ?? "").prefix(350)),
                     entry["displaytime", default: "NT"]])
            }
        }
        for relay in relays {
            let number = relay["number"] as? String ?? "1"
            let name = relay["name"] as? String ?? ""
            let positions = (relay["swimmers"] as? [Fields] ?? []).sorted {
                (Int($0["number", default: ""]) ?? 0) < (Int($1["number", default: ""]) ?? 0)
            }
            let roster = positions.compactMap { swimmerMap[$0["athleteid", default: ""]] }.joined(separator: ", ")
            let detail = "Эстафета · команда " + number + (name.isEmpty ? "" : " · " + name)
            row([String((detail + (roster.isEmpty ? "" : "\n" + roster)).prefix(480)),
                 String(eventLabel(relay["eventid"] as? String ?? "").prefix(350)),
                 relay["displaytime"] as? String ?? "NT"])
        }
        endPage()
        context.closePDF()
        let data = buffer as Data
        guard let pdf = PDFDocument(data: data), pdf.pageCount > 0 else { throw EntryError("PDF не прошёл проверку.") }
        return data
    }
}
