import Foundation

typealias Fields = [String: String]

private extension XMLElement {
    func child(_ tag: String) -> XMLElement? { elements(forName: tag).first }
    func list(_ container: String, _ element: String) -> [XMLElement] {
        child(container)?.elements(forName: element) ?? []
    }
    func value(_ key: String) -> String { attribute(forName: key)?.stringValue ?? "" }
    func set(_ key: String, _ value: String) {
        if value.isEmpty {
            removeAttribute(forName: key)
        } else if let attribute = attribute(forName: key) {
            attribute.stringValue = value
        } else {
            addAttribute(XMLNode.attribute(withName: key, stringValue: value) as! XMLNode)
        }
    }
    func ensure(_ tag: String) -> XMLElement {
        if let element = child(tag) { return element }
        let element = XMLElement(name: tag)
        addChild(element)
        return element
    }
    func values(_ keys: [String]) -> Fields {
        Dictionary(uniqueKeysWithValues: keys.map { ($0, value($0)) })
    }
    func apply(_ fields: Fields, keys: [String]) {
        for key in keys where fields[key] != nil { set(key, fields[key] ?? "") }
    }
}

struct RelayRequest {
    let id: String
    let event: String
    let name: String
    let number: String
    let time: String
    let course: String
    let group: String
    let swimmers: [String]
}

final class LenexDocument {
    private static let clubKeys = ["name", "shortname", "code", "nation", "region"]
    private static let contactKeys = ["name", "email", "phone", "city", "street", "zip", "internet"]
    private static let athleteKeys = ["athleteid", "lastname", "firstname", "birthdate", "gender", "level", "license", "nation"]
    private static let courses = ["SCM", "LCM", "SCY", "SCM16", "SCM20", "SCM33", "SCY20", "SCY27", "SCY33", "SCY36", "SCY40", "SCY50", "OPEN"]
    private let xml: XMLDocument
    private(set) var meetIndex = 0
    private(set) var clubIndex = 0
    private var root: XMLElement { xml.rootElement()! }
    private var meets: [XMLElement] { root.list("MEETS", "MEET") }
    private var meet: XMLElement { meets[meetIndex] }
    private var clubs: [XMLElement] { meet.list("CLUBS", "CLUB") }
    private var club: XMLElement? { clubs.indices.contains(clubIndex) ? clubs[clubIndex] : nil }
    private var athletes: [XMLElement] { club?.list("ATHLETES", "ATHLETE") ?? [] }
    private var relays: [XMLElement] { club?.list("RELAYS", "RELAY") ?? [] }
    private var sessions: [XMLElement] { meet.list("SESSIONS", "SESSION") }
    private var events: [XMLElement] { sessions.flatMap { $0.list("EVENTS", "EVENT") } }

    init(file: Data) throws {
        let data = try LenexArchive.xml(from: file)
        // Reject document type definitions before Foundation parses internal entities.
        let token = "<!DOCTYPE"
        let encodings: [String.Encoding] = [.utf8, .utf16LittleEndian, .utf16BigEndian, .utf32LittleEndian, .utf32BigEndian]
        guard !encodings.contains(where: { data.range(of: token.data(using: $0)!) != nil }) else {
            throw EntryError("XML с объявлением DTD не поддерживается.")
        }
        do {
            xml = try XMLDocument(data: data, options: [.nodeLoadExternalEntitiesNever, .nodePreserveCDATA])
        } catch {
            throw EntryError("Не удалось прочитать XML. Выберите приглашение или заявку LENEX.")
        }
        guard xml.dtd == nil, let root = xml.rootElement(), root.name == "LENEX",
              ["2.0", "3.0"].contains(root.value("version")) else {
            throw EntryError("Поддерживаются документы LENEX 2.0 и 3.0.")
        }
        guard !meets.isEmpty else { throw EntryError("В файле нет соревнований.") }
        for item in meets {
            let ids = item.list("SESSIONS", "SESSION").flatMap { session in
                session.list("EVENTS", "EVENT").map { $0.value("eventid") }
            }
            guard !ids.contains(""), Set(ids).count == ids.count else {
                throw EntryError("В программе соревнований отсутствуют или повторяются ID дистанций.")
            }
        }
    }

    func select(meet index: Int) throws {
        guard meets.indices.contains(index) else { throw EntryError("Соревнования не найдены.") }
        meetIndex = index
        clubIndex = 0
    }

    func select(club index: Int) throws {
        guard clubs.indices.contains(index) else { throw EntryError("Команда не найдена.") }
        clubIndex = index
    }

    func saveClub(_ input: Fields, contact: Fields, isNew: Bool) throws {
        let fields = input.mapValues(Self.clean)
        let contact = contact.mapValues(Self.clean)
        guard !fields["name", default: ""].isEmpty else { throw EntryError("Укажите название команды.") }
        guard fields["shortname", default: ""].count <= 20 else { throw EntryError("Сокращение может содержать до 20 символов.") }
        let email = contact["email", default: ""]
        guard email.isEmpty || email.range(of: #"^[^\s@]+@[^\s@]+\.[^\s@]+$"#, options: .regularExpression) != nil
        else { throw EntryError("Проверьте адрес электронной почты.") }
        let node: XMLElement
        if let current = club, !isNew {
            node = current
        } else {
            node = XMLElement(name: "CLUB")
            meet.ensure("CLUBS").addChild(node)
            clubIndex = clubs.count - 1
        }
        node.apply(fields, keys: Self.clubKeys)
        node.set("nation", fields["nation", default: ""].uppercased())
        if contact.values.contains(where: { !$0.isEmpty }) || node.child("CONTACT") != nil {
            node.ensure("CONTACT").apply(contact, keys: Self.contactKeys)
        }
    }

    func saveAthlete(_ input: Fields) throws {
        var fields = input.mapValues(Self.clean)
        guard let club = club else { throw EntryError("Сначала создайте команду.") }
        let id = fields["athleteid", default: ""]
        guard !fields["firstname", default: ""].isEmpty, !fields["lastname", default: ""].isEmpty else {
            throw EntryError("Введите фамилию и имя участника.")
        }
        let enteredDate = fields["birthdate", default: ""]
        let dateParts = enteredDate.split(separator: ".", omittingEmptySubsequences: false)
        let birthdate = dateParts.map({ $0.count }) == [2, 2, 4]
            ? dateParts.reversed().joined(separator: "-") : enteredDate
        guard let birth = Self.date(birthdate), birth <= Date(),
              let year = Calendar(identifier: .gregorian).dateComponents([.year], from: birth).year, year >= 1900
        else { throw EntryError("Введите корректную дату рождения.") }
        fields["birthdate"] = birthdate
        guard ["F", "M", "N"].contains(fields["gender", default: ""]) else { throw EntryError("Укажите пол участника.") }

        let node: XMLElement
        if id.isEmpty {
            let used = clubs.flatMap { $0.list("ATHLETES", "ATHLETE") }.map { $0.value("athleteid") }
            let taken = Set(used.compactMap(Int.init))
            var next = 1
            while taken.contains(next) { next += 1 }
            node = XMLElement(name: "ATHLETE")
            node.set("athleteid", String(next))
            club.ensure("ATHLETES").addChild(node)
        } else {
            node = try athlete(id)
        }
        node.apply(fields, keys: Self.athleteKeys.filter { $0 != "athleteid" })
        node.set("nation", fields["nation", default: ""].uppercased())
    }

    func removeAthlete(_ id: String) throws {
        let node = try athlete(id)
        for relay in relays {
            for entry in relay.list("ENTRIES", "ENTRY") {
                if entry.list("RELAYPOSITIONS", "RELAYPOSITION").contains(where: { $0.value("athleteid") == id }) {
                    throw EntryError("Участник указан в эстафете. Сначала измените её состав.")
                }
            }
        }
        node.detach()
    }

    func setEntry(athlete id: String, event eventID: String, time: String, course: String, group: String) throws {
        let swimmer = try athlete(id)
        let event = try event(eventID)
        guard relayCount(event) == 1, isEntryRound(event) else { throw EntryError("На эту дистанцию нельзя подать индивидуальную заявку.") }
        let gender = event.value("gender")
        guard ["", "X", swimmer.value("gender")].contains(gender) else {
            throw EntryError("Пол участника не соответствует категории дистанции.")
        }
        let time = try Self.swimTime(time)
        try validateCourse(course)
        let group = try resolvedGroup(group, event: event, swimmer: swimmer)
        let current = swimmer.list("ENTRIES", "ENTRY").first { $0.value("eventid") == eventID }
        let node = current ?? XMLElement(name: "ENTRY")
        node.apply(["eventid": eventID, "entrytime": time, "entrycourse": course, "agegroupid": group],
                   keys: ["eventid", "entrytime", "entrycourse", "agegroupid"])
        if current == nil { swimmer.ensure("ENTRIES").addChild(node) }
    }

    func removeEntry(athlete id: String, event: String) throws {
        let swimmer = try athlete(id)
        guard let entry = swimmer.list("ENTRIES", "ENTRY").first(where: { $0.value("eventid") == event }) else {
            throw EntryError("Старт не найден.")
        }
        entry.detach()
    }

    func saveRelay(_ request: RelayRequest) throws {
        guard let club = club else { throw EntryError("Сначала создайте команду.") }
        let event = try event(request.event)
        let count = relayCount(event)
        guard count > 1, count <= 32, isEntryRound(event), request.swimmers.count == count else {
            throw EntryError("Проверьте дистанцию и число этапов эстафеты.")
        }
        guard let teamNumber = Int(request.number), (1...999).contains(teamNumber) else {
            throw EntryError("Номер эстафетной команды должен быть от 1 до 999.")
        }
        let time = try Self.swimTime(request.time)
        try validateCourse(request.course)
        let group = try resolvedGroup(request.group, event: event, swimmer: nil)
        let roster = request.swimmers.filter { !$0.isEmpty }
        let gender = event.value("gender").isEmpty ? "X" : event.value("gender")
        guard ["F", "M", "X"].contains(gender) else { throw EntryError("Категория эстафеты не поддерживается.") }
        guard Set(roster).count == roster.count else { throw EntryError("Каждый участник может занимать только один этап.") }
        for id in roster {
            let swimmer = try athlete(id)
            guard gender == "X" || swimmer.value("gender") == gender else {
                throw EntryError("Пол участника не соответствует категории эстафеты.")
            }
        }
        let old = request.id.isEmpty ? nil : try relayEntry(request.id)
        let duplicate = relays.contains { team in
            let number = Int(team.value("number")) ?? 1
            return number == teamNumber && team.list("ENTRIES", "ENTRY").contains { entry in
                entry !== old?.entry && entry.value("eventid") == request.event &&
                    entry.value("agegroupid") == group
            }
        }
        guard !duplicate else { throw EntryError("Команда с таким номером уже заявлена в эту категорию.") }

        let entry = old?.entry ?? XMLElement(name: "ENTRY")
        var team = old?.team ?? XMLElement(name: "RELAY")
        if let old = old, old.team.list("ENTRIES", "ENTRY").count > 1 {
            team = old.team.copy() as! XMLElement
            team.child("ENTRIES")?.detach()
            team.child("RESULTS")?.detach()
            team.removeAttribute(forName: "relayid")
            entry.detach()
        }
        let ageGroup = event.list("AGEGROUPS", "AGEGROUP").first { $0.value("agegroupid") == group }
        team.apply(["name": Self.clean(request.name), "gender": gender, "number": String(teamNumber)],
                   keys: ["name", "gender", "number"])
        for key in ["agemin", "agemax", "agetotalmin", "agetotalmax"] {
            team.set(key, ageGroup?.value(key).nilIfEmpty ?? "-1")
        }
        entry.apply(["eventid": request.event, "entrytime": time, "entrycourse": request.course, "agegroupid": group],
                    keys: ["eventid", "entrytime", "entrycourse", "agegroupid"])
        let positions = entry.child("RELAYPOSITIONS")
        let current = positions?.elements(forName: "RELAYPOSITION") ?? []
        for (index, id) in request.swimmers.enumerated() {
            let number = String(index + 1)
            let existing = current.first { $0.value("number") == number }
            if id.isEmpty {
                existing?.detach()
            } else if existing?.value("athleteid") != id {
                existing?.detach()
                let position = XMLElement(name: "RELAYPOSITION")
                position.set("number", number)
                position.set("athleteid", id)
                entry.ensure("RELAYPOSITIONS").addChild(position)
            }
        }
        if positions?.elements(forName: "RELAYPOSITION").isEmpty == true { positions?.detach() }
        if entry.parent == nil { team.ensure("ENTRIES").addChild(entry) }
        if team.parent == nil { club.ensure("RELAYS").addChild(team) }
    }

    func removeRelay(_ id: String) throws {
        let pair = try relayEntry(id)
        pair.entry.detach()
        if pair.team.list("ENTRIES", "ENTRY").isEmpty, pair.team.child("RESULTS") == nil { pair.team.detach() }
    }

    func snapshot(filename: String) -> [String: Any] {
        let meetFields = ["name", "city", "nation", "course", "deadline"]
        let mappedSessions = sessions.map { session -> [String: Any] in
            var values: [String: Any] = session.values(["number", "name", "date", "daytime", "course"])
            values["events"] = session.list("EVENTS", "EVENT").map(eventData)
            return values
        }
        let mappedAthletes = athletes.map { node -> [String: Any] in
            var values: [String: Any] = node.values(Self.athleteKeys)
            values["entries"] = node.list("ENTRIES", "ENTRY").map(entryFields)
            return values
        }
        let mappedRelays = relays.enumerated().flatMap { teamIndex, team in
            team.list("ENTRIES", "ENTRY").enumerated().map { entryIndex, entry -> [String: Any] in
                var values: [String: Any] = entryFields(entry)
                values["id"] = "\(teamIndex):\(entryIndex)"
                values["name"] = team.value("name")
                values["number"] = team.value("number").nilIfEmpty ?? "1"
                values["swimmers"] = entry.list("RELAYPOSITIONS", "RELAYPOSITION").map { $0.values(["number", "athleteid"]) }
                return values
            }
        }
        let data: [String: Any] = club.map { node in
            var values: [String: Any] = node.values(Self.clubKeys)
            values["contact"] = node.child("CONTACT")?.values(Self.contactKeys) ?? [:]
            return values
        } ?? [:]

        return [
            "filename": filename, "version": root.value("version"),
            "meetIndex": meetIndex, "meets": meets.map { $0.values(meetFields) },
            "clubIndex": clubIndex, "clubNames": clubs.map { $0.value("name") }, "club": data,
            "sessions": mappedSessions, "athletes": mappedAthletes, "relays": mappedRelays,
            "ageDate": ageReference(), "warnings": warnings()
        ]
    }

    func draft() -> Data { serialized(xml) }

    func exportXML() throws -> Data {
        guard let club = club else { throw EntryError("Сначала создайте команду.") }
        guard !club.value("name").isEmpty else { throw EntryError("Укажите название команды.") }
        guard athletes.contains(where: { !$0.list("ENTRIES", "ENTRY").isEmpty }) ||
              relays.contains(where: { !$0.list("ENTRIES", "ENTRY").isEmpty }) else {
            throw EntryError("Добавьте хотя бы один индивидуальный или эстафетный старт.")
        }

        let copy = xml.copy() as! XMLDocument
        let root = copy.rootElement()!
        let exportMeets = root.list("MEETS", "MEET")
        let exportMeet = exportMeets[meetIndex]
        for (index, node) in exportMeets.enumerated() where index != meetIndex { node.detach() }
        let exportClubs = exportMeet.list("CLUBS", "CLUB")
        let exportClub = exportClubs[clubIndex]
        for (index, node) in exportClubs.enumerated() where index != clubIndex { node.detach() }

        let relayIDs = Set(exportClub.list("RELAYS", "RELAY").flatMap { relay in
            relay.list("ENTRIES", "ENTRY").flatMap { $0.list("RELAYPOSITIONS", "RELAYPOSITION").map { $0.value("athleteid") } }
        })
        for swimmer in exportClub.list("ATHLETES", "ATHLETE") {
            if swimmer.list("ENTRIES", "ENTRY").isEmpty && !relayIDs.contains(swimmer.value("athleteid")) {
                swimmer.detach()
            } else {
                swimmer.child("RESULTS")?.detach()
            }
        }
        for relay in exportClub.list("RELAYS", "RELAY") {
            if relay.list("ENTRIES", "ENTRY").isEmpty { relay.detach() }
            else { relay.child("RESULTS")?.detach() }
        }
        let constructor = XMLElement(name: "CONSTRUCTOR")
        constructor.set("name", "SwimEntry")
        constructor.set("version", Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.1")
        constructor.ensure("CONTACT").set("name", "SwimEntry")
        root.child("CONSTRUCTOR")?.detach()
        root.insertChild(constructor, at: 0)
        let stamp = ISO8601DateFormatter()
        root.set("created", String(stamp.string(from: Date()).dropLast()))
        return serialized(copy)
    }

    static func csvCell(_ value: String) -> String {
        let initial = value.trimmingCharacters(in: .whitespacesAndNewlines).first ?? " "
        let sanitized = "=+-@\t\r\n".contains(initial) || value.hasPrefix("\t") || value.hasPrefix("\r") || value.hasPrefix("\n")
            ? "'" + value : value
        return "\"" + sanitized.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }

    func csv() throws -> Data {
        _ = try exportXML()
        let eventMap = Dictionary(uniqueKeysWithValues: events.map { ($0.value("eventid"), $0) })
        let rows = athletes.flatMap { swimmer in
            swimmer.list("ENTRIES", "ENTRY").map { entry in
                [
                    "Индивидуальный", swimmer.value("lastname") + " " + swimmer.value("firstname"),
                    swimmer.value("birthdate"), swimmer.value("level"), eventMap[entry.value("eventid")]?.value("number") ?? "",
                    entry.value("eventid"), description(eventMap[entry.value("eventid")]),
                    Self.displaySwimTime(entry.value("entrytime")), entry.value("entrycourse"), entry.value("agegroupid")
                ]
            }
        } + relays.flatMap { team in
            team.list("ENTRIES", "ENTRY").map { entry in
                [
                    "Эстафета", team.value("name").nilIfEmpty ?? "Команда " + team.value("number"), "", "",
                    eventMap[entry.value("eventid")]?.value("number") ?? "", entry.value("eventid"),
                    description(eventMap[entry.value("eventid")]), Self.displaySwimTime(entry.value("entrytime")),
                    entry.value("entrycourse"), entry.value("agegroupid")
                ]
            }
        }
        let headers = ["Тип", "Участник или команда", "Дата рождения", "Разряд", "Номер дистанции", "ID дистанции", "Дистанция", "Время", "Бассейн", "ID группы"]
        let csv = ([headers] + rows).map { $0.map(Self.csvCell).joined(separator: ";") }.joined(separator: "\r\n")
        return Data(("\u{FEFF}" + csv + "\r\n").utf8)
    }

    private func serialized(_ document: XMLDocument) -> Data {
        document.characterEncoding = "UTF-8"
        return document.xmlData(options: [.nodePrettyPrint, .nodeCompactEmptyElement])
    }

    private func athlete(_ id: String) throws -> XMLElement {
        guard !id.isEmpty, let athlete = athletes.first(where: { $0.value("athleteid") == id }) else {
            throw EntryError("Участник не найден.")
        }
        return athlete
    }

    private func event(_ id: String) throws -> XMLElement {
        guard let event = events.first(where: { $0.value("eventid") == id }) else {
            throw EntryError("Дистанция не найдена.")
        }
        return event
    }

    private func relayEntry(_ id: String) throws -> (team: XMLElement, entry: XMLElement) {
        let bits = id.split(separator: ":").compactMap { Int($0) }
        guard bits.count == 2, relays.indices.contains(bits[0]) else { throw EntryError("Эстафета не найдена.") }
        let team = relays[bits[0]]
        let entries = team.list("ENTRIES", "ENTRY")
        guard entries.indices.contains(bits[1]) else { throw EntryError("Эстафета не найдена.") }
        return (team, entries[bits[1]])
    }

    private func eventData(_ event: XMLElement) -> [String: Any] {
        var data: [String: Any] = event.values(["eventid", "number", "round", "gender", "daytime", "preveventid"])
        data["label"] = description(event)
        data["relaycount"] = relayCount(event)
        data["canEnter"] = isEntryRound(event)
        data["groups"] = event.list("AGEGROUPS", "AGEGROUP").map { $0.values(["agegroupid", "name", "agemin", "agemax", "agetotalmin", "agetotalmax", "levels"]) }
        return data
    }

    private func entryFields(_ node: XMLElement) -> Fields {
        var fields = node.values(["eventid", "entrytime", "entrycourse", "agegroupid", "status"])
        fields["displaytime"] = Self.displaySwimTime(fields["entrytime", default: ""])
        return fields
    }

    private func description(_ event: XMLElement?) -> String {
        guard let style = event?.child("SWIMSTYLE") else { return "Дистанция " + (event?.value("number") ?? "—") }
        let names = [
            "FREE": "вольный стиль", "BACK": "на спине", "BREAST": "брасс", "FLY": "баттерфляй",
            "MEDLEY": "комплекс", "IMRELAY": "комплекс", "APNEA": "апноэ",
            "BIFINS": "в ластах", "SURFACE": "в моноласте", "IMMERSION": "подводное плавание"
        ]
        let stroke = style.value("stroke")
        let label = style.value("name").nilIfEmpty ?? names[stroke] ?? stroke
        let count = event.map(relayCount) ?? 1
        let prefix = count > 1 ? "\(count) × " : ""
        let course = (event?.parent?.parent as? XMLElement)?.value("course").nilIfEmpty ?? meet.value("course")
        return prefix + style.value("distance") + (course.hasPrefix("SCY") ? " ярд · " : " м · ") + label
    }

    private func relayCount(_ event: XMLElement) -> Int { Int(event.child("SWIMSTYLE")?.value("relaycount") ?? "") ?? 1 }

    private func isEntryRound(_ event: XMLElement) -> Bool {
        let prev = Int(event.value("preveventid")) ?? 0
        let round = event.value("round")
        return prev <= 0 && !["FHT", "SEM", "SO"].contains(round)
    }

    private func ageReference() -> Fields {
        let settings = meet.child("AGEDATE")
        let date = settings?.value("value").nilIfEmpty ?? sessions.first?.value("date") ?? ""
        return ["date": date, "type": settings?.value("type").nilIfEmpty ?? "YEAR"]
    }

    private func age(_ athlete: XMLElement) -> Int? {
        let reference = ageReference()
        guard let birth = Self.date(athlete.value("birthdate")), let date = Self.date(reference["date"] ?? ""),
              birth <= date else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        if ["DATE", "AGE"].contains(reference["type", default: ""]) {
            return calendar.dateComponents([.year], from: birth, to: date).year
        }
        return calendar.component(.year, from: date) - calendar.component(.year, from: birth)
    }

    private func eligible(_ group: XMLElement, swimmer: XMLElement) -> Bool {
        if let age = age(swimmer) {
            let min = Int(group.value("agemin")) ?? -1
            let max = Int(group.value("agemax")) ?? -1
            if (min >= 0 && age < min) || (max >= 0 && age > max) { return false }
        }
        let levels = group.value("levels").split(whereSeparator: { ",; ".contains($0) })
        let level = swimmer.value("level")
        return levels.isEmpty || level.isEmpty || levels.contains(Substring(level))
    }

    private func resolvedGroup(_ id: String, event: XMLElement, swimmer: XMLElement?) throws -> String {
        let groups = event.list("AGEGROUPS", "AGEGROUP")
        if let swimmer = swimmer, let birth = Self.date(swimmer.value("birthdate")),
           let reference = Self.date(ageReference()["date"] ?? ""), birth > reference {
            throw EntryError("Дата рождения позже даты расчёта возраста.")
        }
        let available = swimmer.map { node in groups.filter { eligible($0, swimmer: node) } } ?? groups
        if !id.isEmpty {
            guard available.contains(where: { $0.value("agegroupid") == id }) else {
                throw EntryError("Возрастная группа не подходит для выбранной дистанции или участника.")
            }
            return id
        }
        guard !groups.isEmpty else { return "" }
        guard !available.isEmpty else { throw EntryError("Возраст или разряд участника не подходит для этой дистанции.") }
        if available.count == 1 { return available[0].value("agegroupid") }
        throw EntryError("Выберите возрастную группу из списка.")
    }

    private func validateCourse(_ course: String) throws {
        guard course.isEmpty || Self.courses.contains(course) else { throw EntryError("Выберите бассейн из списка.") }
    }

    private func warnings() -> [String] {
        let map = Dictionary(uniqueKeysWithValues: events.map { ($0.value("eventid"), $0) })
        var warnings: [String] = []
        for swimmer in athletes {
            for entry in swimmer.list("ENTRIES", "ENTRY") {
                let name = swimmer.value("lastname") + " " + swimmer.value("firstname")
                guard let event = map[entry.value("eventid")] else {
                    warnings.append("\(name): дистанция с ID \(entry.value("eventid")) отсутствует в программе.")
                    continue
                }
                let group = entry.value("agegroupid")
                if !group.isEmpty, let node = event.list("AGEGROUPS", "AGEGROUP").first(where: { $0.value("agegroupid") == group }),
                   !eligible(node, swimmer: swimmer) {
                    warnings.append("\(name): проверьте возрастную группу на дистанции № \(event.value("number")).")
                }
            }
        }
        for team in relays {
            for entry in team.list("ENTRIES", "ENTRY") {
                guard let event = map[entry.value("eventid")] else {
                    warnings.append("Эстафета: дистанция с ID \(entry.value("eventid")) отсутствует в программе.")
                    continue
                }
                let positions = entry.list("RELAYPOSITIONS", "RELAYPOSITION").filter { (Int($0.value("number")) ?? 0) > 0 }
                if positions.count != relayCount(event) {
                    warnings.append("Эстафета № \(event.value("number")), команда \(team.value("number").nilIfEmpty ?? "1"): состав заполнен не полностью.")
                }
            }
        }
        return warnings
    }

    static func swimTime(_ raw: String) throws -> String {
        let value = clean(raw).uppercased().replacingOccurrences(of: ",", with: ".")
        if value.isEmpty || value == "NT" { return "NT" }
        let message = EntryError("Введите время в формате 01:05:32 или шестью цифрами 010532. Для заявки без времени оставьте поле пустым.")
        func isDigits(_ part: Substring) -> Bool { part.utf8.allSatisfy { (48...57).contains($0) } }
        func encode(_ minutes: Int, _ seconds: Int, _ hundredths: Int) throws -> String {
            guard minutes <= 5999, seconds < 60 else { throw message }
            return String(format: "%02d:%02d:%02d.%02d", minutes / 60, minutes % 60, seconds, hundredths)
        }

        if (6...8).contains(value.count), isDigits(value[...]) {
            return try encode(Int(value.dropLast(4))!, Int(value.dropLast(2).suffix(2))!, Int(value.suffix(2))!)
        }
        let display = value.split(separator: ":", omittingEmptySubsequences: false)
        if display.count == 3, !value.contains(".") {
            guard (1...4).contains(display[0].count), display[1].count == 2, display[2].count == 2,
                  display.allSatisfy(isDigits) else { throw message }
            return try encode(Int(display[0])!, Int(display[1])!, Int(display[2])!)
        }

        let parts = value.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count <= 2 else { throw message }
        let clock = parts[0].split(separator: ":", omittingEmptySubsequences: false)
        guard (1...3).contains(clock.count), clock.allSatisfy({ (1...2).contains($0.count) && isDigits($0) }) else { throw message }
        let numbers = clock.compactMap { Int($0) }
        let fraction = parts.count == 2 ? String(parts[1]) : "0"
        guard (1...2).contains(fraction.count), fraction.utf8.allSatisfy({ (48...57).contains($0) }),
              let seconds = numbers.last, let hundredths = Int(fraction) else { throw message }
        let hours = numbers.count == 3 ? numbers[0] : 0
        let mins = numbers.count >= 2 ? numbers[numbers.count - 2] : 0
        let cents = hundredths * (fraction.count == 1 ? 10 : 1)
        if numbers.count == 1 { return try encode(seconds / 60, seconds % 60, cents) }
        guard mins < 60 else { throw message }
        return try encode(hours * 60 + mins, seconds, cents)
    }

    static func displaySwimTime(_ raw: String) -> String {
        guard let encoded = try? swimTime(raw) else { return raw }
        guard encoded != "NT" else { return encoded }
        let parts = encoded.split(whereSeparator: { $0 == ":" || $0 == "." }).compactMap { Int($0) }
        return String(format: "%02d:%02d:%02d", parts[0] * 60 + parts[1], parts[2], parts[3])
    }

    private static func date(_ string: String) -> Date? {
        let parts = string.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.map({ $0.count }) == [4, 2, 2], let y = Int(parts[0]), let m = Int(parts[1]), let d = Int(parts[2]) else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let components = DateComponents(year: y, month: m, day: d)
        guard components.isValidDate(in: calendar) else { return nil }
        return calendar.date(from: components)
    }

    private static func clean(_ value: String) -> String {
        value.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
