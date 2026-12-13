import Foundation
import PDFKit

enum Checks {
    static func assert(_ condition: Bool, _ label: String) throws {
        guard condition else { throw EntryError("FAIL: " + label) }
        print("PASS: " + label)
    }

    static func rejects(_ label: String, _ block: () throws -> Void) throws {
        do { try block() }
        catch {
            print("PASS: " + label)
            return
        }
        throw EntryError("FAIL: " + label)
    }

    static func athletes(_ document: LenexDocument) -> [[String: Any]] {
        document.snapshot(filename: "")["athletes"] as? [[String: Any]] ?? []
    }

    static func entries(_ document: LenexDocument) -> [Fields] {
        athletes(document).flatMap { $0["entries"] as? [Fields] ?? [] }
    }
}

@main
struct Tests {
    static func main() throws {
        let arguments = CommandLine.arguments
        let invite = try Data(contentsOf: URL(fileURLWithPath: arguments[1]))
        let fixture = try LenexDocument(file: invite)
        let initial = Checks.entries(fixture)
        try Checks.assert(initial.count == 1, "open sample LEF")
        try Checks.assert(try LenexDocument.swimTime("1:05,32") == "00:01:05.32", "normalise comma and minutes")
        try Checks.assert(try LenexDocument.swimTime("29.8") == "00:00:29.80", "normalise decimal seconds")
        try Checks.assert((try? LenexDocument.swimTime("010532")) == "00:01:05.32", "six digits encode minutes, seconds, hundredths")
        try Checks.assert((try? LenexDocument.swimTime("01:05:32")) == "00:01:05.32", "colon-separated time maps to LENEX")
        try Checks.assert((try? LenexDocument.swimTime("125:07:04")) == "02:05:07.04", "total minutes preserve times above one hour")
        try Checks.assert((try? LenexDocument.swimTime("59995999")) == "99:59:59.99", "maximum LENEX time via compact entry")
        try Checks.assert(LenexDocument.displaySwimTime("01:02:03.45") == "62:03:45", "imported hours convert to total minutes")
        try Checks.assert(LenexDocument.displaySwimTime("") == "NT", "blank imported time displays as NT")
        try Checks.rejects("reject duration outside LENEX range") { _ = try LenexDocument.swimTime("6000:00:00") }
        try Checks.rejects("reject invalid seconds in compact entry") { _ = try LenexDocument.swimTime("016032") }
        try Checks.rejects("reject incomplete masked entry") { _ = try LenexDocument.swimTime("01:05:3") }
        try Checks.assert(try LenexDocument.swimTime("") == "NT", "blank entry time")
        try Checks.rejects("reject invalid seconds") { _ = try LenexDocument.swimTime("1:62.32") }
        try Checks.rejects("reject invalid time separator") { _ = try LenexDocument.swimTime("1:15.") }
        try Checks.rejects("reject malformed XML") { _ = try LenexDocument(file: Data("<broken>".utf8)) }
        try Checks.rejects("reject XML DTD") {
            _ = try LenexDocument(file: Data(#"<!DOCTYPE LENEX [<!ELEMENT LENEX ANY>]><LENEX version="3.0"><MEETS><MEET/></MEETS></LENEX>"#.utf8))
        }

        let legacy = #"<?xml version="1.0" encoding="Windows-1251"?><LENEX version="2.0"><MEETS><MEET name="Старое приглашение"><CLUBS><CLUB name="Волна"/></CLUBS></MEET></MEETS></LENEX>"#
        let bytes = legacy.data(using: .windowsCP1251)!
        let legacyDoc = try LenexDocument(file: bytes)
        try Checks.assert((legacyDoc.snapshot(filename: "")["club"] as? [String: Any])?["name"] as? String == "Волна",
                          "LENEX 2.0 Windows-1251 with Cyrillic")

        try fixture.saveClub(["name": "Клуб «Север & Юг»", "shortname": "Север", "nation": "rus"],
                             contact: ["name": "Тест Тестов", "email": "entry@example.org"], isNew: true)
        try fixture.saveAthlete(["athleteid": "", "firstname": "Ёлка", "lastname": "Щукина",
                                "birthdate": "2012-01-21", "gender": "F", "level": "II"])
        let swimmer = Checks.athletes(fixture)[0]["athleteid"] as! String
        try Checks.assert(swimmer != "1", "athlete IDs unique across clubs")
        try Checks.rejects("reject invalid date") {
            try fixture.saveAthlete(["firstname": "А", "lastname": "Б", "birthdate": "2012-02-31", "gender": "M"])
        }
        try Checks.rejects("reject incorrect event gender") {
            try fixture.setEntry(athlete: swimmer, event: "102", time: "1:03", course: "", group: "")
        }
        try Checks.rejects("reject incorrect age group") {
            try fixture.setEntry(athlete: swimmer, event: "101", time: "1:03", course: "", group: "12")
        }

        try fixture.setEntry(athlete: swimmer, event: "101", time: "32.56", course: "SCM", group: "")
        let output = try LenexArchive.lxf(fixture.exportXML())
        let restored = try LenexDocument(file: output)
        let actual = Checks.entries(restored).first
        try Checks.assert(actual?["eventid"] == "101" && actual?["entrytime"] == "00:00:32.56" && actual?["agegroupid"] == "11",
                          "write ZIP, reopen, preserve event ID, age group and seed time")
        let restoredState = restored.snapshot(filename: "")
        try Checks.assert((restoredState["clubNames"] as? [String]) == ["Клуб «Север & Юг»"], "export only the selected club")
        try Checks.assert(Checks.athletes(restored).first?["lastname"] as? String == "Щукина", "UTF-8 Cyrillic round trip")
        try Checks.assert(Checks.athletes(restored).first?["level"] as? String == "II", "sports rank round trip")

        var truncated = output
        truncated.removeLast()
        try Checks.rejects("reject truncated LXF") { _ = try LenexArchive.xml(from: truncated) }
        var corrupt = output
        corrupt[50] ^= 0x55
        try Checks.rejects("reject incorrect LXF CRC") { _ = try LenexArchive.xml(from: corrupt) }

        let csv = try fixture.csv()
        let csvText = String(decoding: csv, as: UTF8.self)
        try Checks.assert(csvText.contains("Щукина") && csvText.contains("\"00:32:56\""), "CSV uses minutes:seconds:hundredths")
        try Checks.assert(LenexDocument.csvCell("=123") == "\"'=123\"", "CSV formula escaped")
        let pdf = try EntryReport.pdf(fixture.snapshot(filename: ""))
        let text = PDFDocument(data: pdf)?.string ?? ""
        try Checks.assert(text.contains("Щукина") && text.contains("00:32:56"), "PDF uses minutes:seconds:hundredths")

        let mixed = RelayRequest(id: "", event: "105", name: "Эстафета", number: "1", time: "2:16", course: "SCM", group: "",
                                 swimmers: [swimmer, "", "", ""])
        try fixture.saveRelay(mixed)
        try Checks.rejects("relay reference prevents deletion") { try fixture.removeAthlete(swimmer) }
        let relayResult = try LenexDocument(file: LenexArchive.lxf(fixture.exportXML()))
        let relays = relayResult.snapshot(filename: "")["relays"] as? [[String: Any]]
        try Checks.assert(relays?.first?["swimmers"] as? [Fields] == [["number": "1", "athleteid": swimmer]], "relay position round trip")
        let relayCSV = String(decoding: try fixture.csv(), as: UTF8.self)
        let relayPDF = PDFDocument(data: try EntryReport.pdf(fixture.snapshot(filename: "")))?.string ?? ""
        try Checks.assert(relayCSV.contains("\"02:16:00\"") && relayPDF.contains("02:16:00"), "relay time uses the same format in CSV and PDF")
        try fixture.removeRelay("0:0")
        try fixture.removeEntry(athlete: swimmer, event: "101")
        try fixture.removeAthlete(swimmer)
        try Checks.assert(Checks.athletes(fixture).isEmpty, "remove relay, individual entry and athlete")
        try Checks.rejects("empty export blocked") { _ = try fixture.exportXML() }

        if arguments.count > 2 {
            let real = try LenexDocument(file: Data(contentsOf: URL(fileURLWithPath: arguments[2])))
            let snap = real.snapshot(filename: "")
            let sessions = snap["sessions"] as? [[String: Any]] ?? []
            let events = sessions.flatMap { $0["events"] as? [[String: Any]] ?? [] }
            guard let first = events.first, let id = first["eventid"] as? String else {
                throw EntryError("No real fixture events.")
            }
            try Checks.assert(sessions.count == 3 && events.count > 20, "real Splash Meet Manager LXF: compressed LEF and program loaded")
            try real.saveClub(["name": "Проверка SwimEntry"], contact: [:], isNew: true)
            try real.saveAthlete(["firstname": "Анна", "lastname": "Тестова", "birthdate": "2017-01-09", "gender": "F"])
            let idathlete = Checks.athletes(real)[0]["athleteid"] as! String
            try real.setEntry(athlete: idathlete, event: id, time: "24,15", course: "SCM", group: "")
            let exported = try real.exportXML()
            let reopened = try LenexDocument(file: LenexArchive.lxf(exported))
            try Checks.assert(Checks.entries(reopened).first?["eventid"] == id &&
                              Checks.entries(reopened).first?["entrytime"] == "00:00:24.15" &&
                              reopened.snapshot(filename: "")["sessions"] is [[String: Any]],
                              "real LXF: one entry exported and reopened")
            try Checks.assert(String(decoding: exported, as: UTF8.self).contains("hytek.courseorder=\"S\""), "organizer extension survives")
            if arguments.count > 3 {
                try LenexArchive.lxf(exported).write(to: URL(fileURLWithPath: arguments[3]), options: .atomic)
            }
        }
    }
}
