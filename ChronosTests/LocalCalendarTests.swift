import XCTest
@testable import Chronos

/// The on-device calendar ("Use on this iPhone"): recurrence expansion, the local /ui-api backend and the
/// quick-add parser. Fixed "now": Wednesday 16 December 2026, 08:00 local time.
final class LocalCalendarTests: XCTestCase {
    let cal = Calendar.current
    var now: Date { local(2026, 12, 16, 8) }

    func local(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 0, _ min: Int = 0) -> Date {
        cal.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min))!
    }

    func tempBackend() -> (LocalBackend, URL) {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("chronos-test-\(UUID().uuidString).json")
        let b = LocalBackend(fileURL: url)
        let fixed = now
        b.now = { fixed }
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return (b, url)
    }

    func call(_ b: LocalBackend, _ method: String, _ path: String, _ query: String = "", _ body: [String: Any]? = nil) -> (Int, Any?) {
        let data = body.flatMap { try? JSONSerialization.data(withJSONObject: $0) }
        let (status, out) = b.answer(method: method, path: path, query: query, body: data)
        return (status, out.isEmpty ? nil : try? JSONSerialization.jsonObject(with: out, options: [.fragmentsAllowed]))
    }

    func range(_ from: Date, _ to: Date) -> String { "from=\(enc(ISO.string(from)))&to=\(enc(ISO.string(to)))" }

    // MARK: RRule

    func testRRuleParsing() {
        let r = RRule("RRULE:FREQ=WEEKLY;BYDAY=MO,WE;INTERVAL=2;COUNT=5")
        XCTAssertEqual(r?.freq, .weekly)
        XCTAssertEqual(r?.byDay, [2, 4])
        XCTAssertEqual(r?.interval, 2)
        XCTAssertEqual(r?.count, 5)
        XCTAssertNil(RRule("FREQ=HOURLY"))
        XCTAssertNil(RRule(""))
        XCTAssertNil(RRule(nil))
    }

    func testDailyCountAndUntil() {
        let start = local(2026, 12, 1, 9)
        XCTAssertEqual(RRule("FREQ=DAILY;COUNT=3")!.starts(from: start, before: local(2027, 1, 1)).count, 3)
        let until = RRule("FREQ=DAILY;UNTIL=20261205")!.starts(from: start, before: local(2027, 1, 1))
        XCTAssertEqual(until.count, 5)
        XCTAssertEqual(until.last, local(2026, 12, 5, 9))
    }

    func testCountIncludesOccurrencesBeforeTheWindow() {
        let start = local(2026, 12, 1, 9)
        // 10 daily occurrences: 1–10 December. Asking from the 8th returns only 8, 9, 10.
        let s = RRule("FREQ=DAILY;COUNT=10")!.starts(from: start, notBefore: local(2026, 12, 8), before: local(2027, 1, 1))
        XCTAssertEqual(s, [local(2026, 12, 8, 9), local(2026, 12, 9, 9), local(2026, 12, 10, 9)])
    }

    func testWeeklyByDayStartsMidWeek() {
        // Starts Wednesday 16 Dec, repeats Monday + Wednesday.
        let s = RRule("FREQ=WEEKLY;BYDAY=MO,WE")!.starts(from: local(2026, 12, 16, 7), before: local(2026, 12, 29))
        XCTAssertEqual(s, [local(2026, 12, 16, 7), local(2026, 12, 21, 7), local(2026, 12, 23, 7), local(2026, 12, 28, 7)])
    }

    func testMonthlyOn31stSkipsShortMonths() {
        let s = RRule("FREQ=MONTHLY")!.starts(from: local(2027, 1, 31, 10), before: local(2027, 6, 1))
        XCTAssertEqual(s, [local(2027, 1, 31, 10), local(2027, 3, 31, 10), local(2027, 5, 31, 10)])
    }

    func testOldDailySeriesStillShowsToday() {
        // A daily series that began years ago must still appear (the expansion limit applies to results, not steps).
        let s = RRule("FREQ=DAILY")!.starts(from: local(2020, 1, 1, 9), notBefore: local(2026, 12, 16), before: local(2026, 12, 17), limit: 10)
        XCTAssertEqual(s, [local(2026, 12, 16, 9)])
    }

    // MARK: LocalBackend

    func testCreateReadUpdateDelete() throws {
        let (b, _) = tempBackend()
        let (st, created) = call(b, "POST", "/ui-api/events", "", [
            "title": "  Dentist ", "start": ISO.offsetString(local(2026, 12, 17, 10)), "end": ISO.offsetString(local(2026, 12, 17, 11)),
            "allDay": false, "location": "Dizengoff 50",
        ])
        XCTAssertEqual(st, 201)
        let ev = try XCTUnwrap(created as? [String: Any])
        let id = try XCTUnwrap(ev["id"] as? String)
        XCTAssertEqual(ev["title"] as? String, "Dentist")
        XCTAssertEqual(ev["calendarId"] as? String, "personal")
        XCTAssertFalse(id.contains(":"))

        let (_, listed) = call(b, "GET", "/ui-api/events", range(local(2026, 12, 17), local(2026, 12, 18)))
        XCTAssertEqual((listed as? [[String: Any]])?.count, 1)
        let (_, other) = call(b, "GET", "/ui-api/events", range(local(2026, 12, 18), local(2026, 12, 19)))
        XCTAssertEqual((other as? [[String: Any]])?.count, 0)

        let (ust, updated) = call(b, "PATCH", "/ui-api/events/\(id)", "", ["title": "Dentist (moved)", "calendarId": "family"])
        XCTAssertEqual(ust, 200)
        XCTAssertEqual((updated as? [String: Any])?["title"] as? String, "Dentist (moved)")
        XCTAssertEqual((updated as? [String: Any])?["calendarId"] as? String, "family")
        XCTAssertEqual((updated as? [String: Any])?["location"] as? String, "Dizengoff 50")

        XCTAssertEqual(call(b, "DELETE", "/ui-api/events/\(id)").0, 204)
        XCTAssertEqual(call(b, "DELETE", "/ui-api/events/\(id)").0, 404)
        XCTAssertEqual(b.snapshot.events.count, 0)
    }

    func testValidation() {
        let (b, _) = tempBackend()
        let s = ISO.offsetString(local(2026, 12, 17, 10)), e = ISO.offsetString(local(2026, 12, 17, 9))
        XCTAssertEqual(call(b, "POST", "/ui-api/events", "", ["title": " ", "start": s, "end": s]).0, 422)
        XCTAssertEqual(call(b, "POST", "/ui-api/events", "", ["title": "x", "start": s, "end": e]).0, 422)
        XCTAssertEqual(call(b, "POST", "/ui-api/events", "", ["title": "x"]).0, 422)
        XCTAssertEqual(call(b, "POST", "/ui-api/events", "", ["title": "x", "start": e, "end": s, "rrule": "FREQ=SECONDLY"]).0, 422)
        XCTAssertEqual(call(b, "POST", "/ui-api/events", "", ["title": String(repeating: "a", count: 501), "start": e, "end": s]).0, 422)
        XCTAssertEqual(call(b, "GET", "/ui-api/events", "from=bad&to=bad").0, 400)
        XCTAssertEqual(call(b, "GET", "/ui-api/plan").0, 404)
        XCTAssertEqual(b.snapshot.events.count, 0)
    }

    func testUnknownCalendarFallsBackToDefault() {
        let (b, _) = tempBackend()
        let (_, ev) = call(b, "POST", "/ui-api/events", "", ["title": "x", "calendarId": "nope",
                                                             "start": ISO.string(local(2026, 12, 17, 9)), "end": ISO.string(local(2026, 12, 17, 10))])
        XCTAssertEqual((ev as? [String: Any])?["calendarId"] as? String, "personal")
    }

    func testAllDayIsStoredAsUtcMidnight() {
        let (b, _) = tempBackend()
        let (st, ev) = call(b, "POST", "/ui-api/events", "", ["title": "Trip", "allDay": true,
                                                              "start": ISO.allDayString(local(2026, 12, 20)), "end": ISO.allDayString(local(2026, 12, 23))])
        XCTAssertEqual(st, 201)
        XCTAssertEqual((ev as? [String: Any])?["start"] as? String, "2026-12-20T00:00:00.000Z")
        let (_, onDay) = call(b, "GET", "/ui-api/events", range(local(2026, 12, 22), local(2026, 12, 23)))
        XCTAssertEqual((onDay as? [[String: Any]])?.count, 1)
        let (_, after) = call(b, "GET", "/ui-api/events", range(local(2026, 12, 23), local(2026, 12, 24)))
        XCTAssertEqual((after as? [[String: Any]])?.count, 0, "all-day end is exclusive")
    }

    func testRecurringOccurrencesAndSeriesDelete() throws {
        let (b, _) = tempBackend()
        let (_, created) = call(b, "POST", "/ui-api/events", "", ["title": "Gym", "rrule": "FREQ=WEEKLY;BYDAY=MO",
                                                                  "start": ISO.string(local(2026, 12, 21, 7)), "end": ISO.string(local(2026, 12, 21, 8))])
        let master = try XCTUnwrap((created as? [String: Any])?["id"] as? String)
        XCTAssertEqual((created as? [String: Any])?["rrule"] as? String, "RRULE:FREQ=WEEKLY;BYDAY=MO")
        let (_, list) = call(b, "GET", "/ui-api/events", range(local(2026, 12, 20), local(2027, 1, 11)))
        let occ = try XCTUnwrap(list as? [[String: Any]])
        XCTAssertEqual(occ.count, 3) // 21 Dec, 28 Dec, 4 Jan
        XCTAssertTrue(occ.allSatisfy { ($0["id"] as? String)?.hasPrefix(master + ":") == true && $0["seriesId"] as? String == master })
        XCTAssertEqual(call(b, "DELETE", "/ui-api/events/\(occ[0]["id"] as! String)").0, 422, "one occurrence can't be deleted alone")
        XCTAssertEqual(call(b, "DELETE", "/ui-api/events/\(master)").0, 204)
        let (_, empty) = call(b, "GET", "/ui-api/events", range(local(2026, 12, 20), local(2027, 1, 11)))
        XCTAssertEqual((empty as? [[String: Any]])?.count, 0)
    }

    func testPersistsAcrossLaunchesAndErases() {
        let (b, url) = tempBackend()
        _ = call(b, "POST", "/ui-api/events", "", ["title": "Keep me", "start": ISO.string(local(2026, 12, 17, 9)), "end": ISO.string(local(2026, 12, 17, 10))])
        XCTAssertEqual(LocalBackend(fileURL: url).snapshot.events.map(\.title), ["Keep me"])
        b.eraseAll()
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        XCTAssertEqual(LocalBackend(fileURL: url).snapshot.events.count, 0)
        XCTAssertEqual(LocalBackend(fileURL: url).snapshot.calendars.count, 3)
    }

    func testBrief() throws {
        let (b, _) = tempBackend()
        // Today (now = 08:00): 10:00–11:00 and 10:30–12:00 overlap; 14:00–15:00.
        for (t, s, e) in [("A", 10, 11), ("B", 10, 12), ("C", 14, 15)] {
            _ = call(b, "POST", "/ui-api/events", "", ["title": t, "start": ISO.string(local(2026, 12, 16, s, t == "B" ? 30 : 0)), "end": ISO.string(local(2026, 12, 16, e))])
        }
        let (st, raw) = call(b, "GET", "/ui-api/brief")
        XCTAssertEqual(st, 200)
        let brief = try JSONDecoder().decode(Brief.self, from: JSONSerialization.data(withJSONObject: raw!))
        XCTAssertEqual(brief.date, "2026-12-16")
        XCTAssertEqual(brief.busyMinutes, 180)            // 10:00–12:00 merged + 14:00–15:00
        XCTAssertEqual(brief.freeMinutes, 540 - 180)
        XCTAssertEqual(brief.nextEvent?.title, "A")
        XCTAssertEqual(brief.nextEvent?.minutesUntil, 120)
        XCTAssertEqual(brief.conflicts?.count, 1)
        XCTAssertEqual(brief.firstFreeSlot?.minutes, 60)  // 09:00–10:00 (working hours start at 09:00)
        XCTAssertNotNil(brief.observance?.hebrewDate?.he)
        XCTAssertEqual(brief.pending?.count, 0)
    }

    func testParseEndpoint() throws {
        let (b, _) = tempBackend()
        let (st, raw) = call(b, "POST", "/ui-api/parse", "", ["text": "Dentist tomorrow 10:00"])
        XCTAssertEqual(st, 200)
        let p = try JSONDecoder().decode(ServerParse.self, from: JSONSerialization.data(withJSONObject: raw!))
        XCTAssertEqual(p.kind, "event")
        XCTAssertEqual(p.title, "Dentist")
        XCTAssertEqual(ISO.date(p.start), local(2026, 12, 17, 10))
        XCTAssertEqual(call(b, "POST", "/ui-api/parse", "", ["text": ""]).0, 400)
    }

    // MARK: QuickParser

    func parse(_ s: String) -> QuickParser.Result? { QuickParser(now: now, calendar: cal).parse(s) }

    func testParserEnglish() throws {
        let a = try XCTUnwrap(parse("Dentist tomorrow 10:00"))
        XCTAssertEqual(a.title, "Dentist"); XCTAssertEqual(a.start, local(2026, 12, 17, 10)); XCTAssertEqual(a.end, local(2026, 12, 17, 11))
        XCTAssertFalse(a.allDay); XCTAssertNil(a.rrule)

        let g = try XCTUnwrap(parse("Gym every Monday 7am"))
        XCTAssertEqual(g.title, "Gym"); XCTAssertEqual(g.start, local(2026, 12, 21, 7)); XCTAssertEqual(g.rrule, "RRULE:FREQ=WEEKLY;BYDAY=MO")

        let y = try XCTUnwrap(parse("Yoga every Sunday 8am for 45 min"))
        XCTAssertEqual(y.title, "Yoga"); XCTAssertEqual(y.start, local(2026, 12, 20, 8)); XCTAssertEqual(y.end, local(2026, 12, 20, 8, 45))

        let c = try XCTUnwrap(parse("Call mom at 3"))
        XCTAssertEqual(c.title, "Call mom"); XCTAssertEqual(c.start, local(2026, 12, 16, 15))

        let br = try XCTUnwrap(parse("Breakfast 7:00"))
        XCTAssertEqual(br.start, local(2026, 12, 17, 7), "a time already past today means tomorrow")

        let l = try XCTUnwrap(parse("Coffee tomorrow 9am @ Café Levinsky"))
        XCTAssertEqual(l.title, "Coffee"); XCTAssertEqual(l.location, "Café Levinsky"); XCTAssertEqual(l.start, local(2026, 12, 17, 9))

        let d = try XCTUnwrap(parse("Standup every day 9:30"))
        XCTAssertEqual(d.rrule, "RRULE:FREQ=DAILY"); XCTAssertEqual(d.start, local(2026, 12, 16, 9, 30))
    }

    func testParserHebrew() throws {
        let a = try XCTUnwrap(parse("פגישה עם דנה ביום שלישי ב-14:00"))
        XCTAssertEqual(a.title, "פגישה עם דנה"); XCTAssertEqual(a.start, local(2026, 12, 22, 14))

        let b = try XCTUnwrap(parse("שעתיים יוגה מחר בערב ב-7"))
        XCTAssertEqual(b.title, "יוגה"); XCTAssertEqual(b.start, local(2026, 12, 17, 19)); XCTAssertEqual(b.end, local(2026, 12, 17, 21))

        let c = try XCTUnwrap(parse("ריצה כל יום שישי בשעה 6:30 בבוקר"))
        XCTAssertEqual(c.title, "ריצה"); XCTAssertEqual(c.rrule, "RRULE:FREQ=WEEKLY;BYDAY=FR"); XCTAssertEqual(c.start, local(2026, 12, 18, 6, 30))
    }

    func testParserTitleOnlyIsLowConfidenceAllDay() throws {
        let r = try XCTUnwrap(parse("Team sync"))
        XCTAssertEqual(r.title, "Team sync")
        XCTAssertTrue(r.allDay)
        XCTAssertLessThan(r.confidence, 0.6)
        XCTAssertEqual(r.start, local(2026, 12, 16))
    }
}
