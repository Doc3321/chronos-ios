import Foundation

/// Answers every /ui-api request from built-in demo data when the app runs with `-demo` (UI tests,
/// screenshots). Times are relative to "now", so screenshots always look like a live day.
final class DemoURLProtocol: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        let path = request.url?.path ?? ""
        let query = request.url?.query ?? ""
        let method = request.httpMethod ?? "GET"
        let (status, body) = DemoData.answer(method: method, path: path, query: query)
        let res = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": "application/json"])!
        client?.urlProtocol(self, didReceive: res, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: body)
        client?.urlProtocolDidFinishLoading(self)
    }
}

enum DemoData {
    static func iso(_ d: Date) -> String { ISO.string(d) }

    static func at(_ dayOffset: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        let cal = Calendar.current
        let day = cal.date(byAdding: .day, value: dayOffset, to: cal.startOfDay(for: Date()))!
        return cal.date(bySettingHour: hour, minute: minute, second: 0, of: day)!
    }

    static let calendars: [[String: Any]] = [
        ["id": "cal-personal", "name": "Personal", "color": "#3B7BF6", "isDefault": true, "mirrorToGoogle": "off", "googleLinked": false],
        ["id": "cal-google", "name": "Work (Google)", "color": "#7F5AF0", "mirrorToGoogle": "off", "googleLinked": true],
        ["id": "cal-family", "name": "Family", "color": "#E0498F", "mirrorToGoogle": "busy", "googleLinked": false],
    ]

    static func event(_ id: String, _ title: String, _ s: Date, _ e: Date, cal: String = "cal-personal", project: String? = nil,
                      origin: String = "LOCAL", location: String? = nil, allDay: Bool = false, note: String? = nil, rule: String? = nil) -> [String: Any] {
        var d: [String: Any] = ["id": id, "title": title, "start": allDay ? ISO.allDayString(s) : iso(s), "end": allDay ? ISO.allDayString(e) : iso(e),
                                "allDay": allDay, "status": "CONFIRMED", "calendarId": cal, "origin": origin, "kind": "NORMAL"]
        if let project { d["project"] = project }
        if let location { d["location"] = location }
        if let note { d["plannerNote"] = note; d["blockState"] = "scheduled" }
        if let rule { d["ruleId"] = rule }
        return d
    }

    static var events: [[String: Any]] {
        var out: [[String: Any]] = []
        for day in -10...20 {
            let wd = Calendar.current.component(.weekday, from: at(day, 12))
            if wd >= 1 && wd <= 5 {
                out.append(event("standup-\(day)", "Team standup", at(day, 9, 30), at(day, 9, 45), cal: "cal-google", origin: "GOOGLE"))
                out.append(event("deep-\(day)", "Deep work", at(day, 10), at(day, 12), project: "jarvis", note: "Your best focus hours, before the first meeting", rule: "r-deep"))
            }
            if day % 2 == 0 {
                out.append(event("gym-\(day)", "Strength workout", at(day, 18), at(day, 19), project: "forma", location: "Gym", note: "Placed after work; 48h since the last session", rule: "r-gym"))
            }
            if day % 3 == 0 {
                out.append(event("lunch-\(day)", "Lunch with Noa", at(day, 13), at(day, 14), cal: "cal-family", location: "Café Levinsky"))
            }
        }
        out.append(event("review", "Design review", at(0, 15), at(0, 16), cal: "cal-google", origin: "GOOGLE", location: "Zoom"))
        out.append(event("dinner", "Family dinner", at(0, 20), at(0, 21, 30), cal: "cal-family"))
        out.append(event("trip", "Trip to Eilat", at(4, 0), at(7, 0), cal: "cal-family", allDay: true))
        out.append(event("dentist", "Dentist", at(1, 11), at(1, 11, 45), location: "Dizengoff 50"))
        return out
    }

    /// JSON template with time tokens: @D,H,M@ = ISO instant (day offset, hour, minute), @YMD,D@ = date, @NOW@.
    static func t(_ template: String) -> Any {
        var out = template.replacingOccurrences(of: "@NOW@", with: iso(Date()))
        while let r = out.range(of: #"@YMD,-?\d+@"#, options: .regularExpression) {
            let n = Int(out[r].dropFirst(5).dropLast()) ?? 0
            out.replaceSubrange(r, with: ISO.ymd(at(n, 12)))
        }
        while let r = out.range(of: #"@-?\d+,\d+,\d+@"#, options: .regularExpression) {
            let parts = out[r].dropFirst().dropLast().split(separator: ",").compactMap { Int($0) }
            out.replaceSubrange(r, with: parts.count == 3 ? iso(at(parts[0], parts[1], parts[2])) : "")
        }
        return (try? JSONSerialization.jsonObject(with: Data(out.utf8))) ?? NSNull()
    }

    static var pending: Any {
        t("""
        [{"id":"cs-demo-1","status":"DRAFT","origin":"planner","title":"Move 2 workouts to the morning",
          "summary":"Thursday's evening is full; workouts fit better at 07:00.","hash":"\(String(repeating: "a", count: 64))",
          "expiresAt":"@2,9,0@","createdAt":"@NOW@","source":{"project":"forma","name":"FORMA"},
          "preview":{"moves":[
            {"kind":"move","eventId":"gym-2","title":"Strength workout","source":"forma",
             "before":{"start":"@2,18,0@","end":"@2,19,0@","allDay":false},"after":{"start":"@2,7,0@","end":"@2,8,0@","allDay":false}},
            {"kind":"create","eventId":null,"title":"Mobility session","source":"forma","before":null,
             "after":{"start":"@3,7,0@","end":"@3,7,30@","allDay":false}}],
           "blocked":[],"conflicts":[]}}]
        """)
    }

    static func overlay(_ from: Date, _ to: Date) -> Any {
        let s = at(2, 7)
        guard s >= from && s < to else { return [Any]() }
        return t("""
        [{"changeSetId":"cs-demo-1","itemId":"it-1","op":"UPDATE","eventId":"gym-2","title":"Strength workout",
          "start":"@2,7,0@","end":"@2,8,0@","allDay":false,"calendarId":"cal-personal","changeSetTitle":"Move 2 workouts to the morning"}]
        """)
    }

    static var brief: Any {
        t("""
        {"date":"@YMD,0@","generatedAt":"@NOW@","counts":{"events":5,"timed":5,"allDay":0,"busy":4},
         "workMinutes":540,"freeMinutes":215,"freeMinutesRemaining":150,"busyMinutes":325,"busyWorkMinutes":285,
         "plannedFlexibleMinutes":180,"overcommitDelta":-35,"overcommitted":false,
         "conflicts":[{"a":{"id":"review","title":"Design review"},"b":{"id":"gym-0","title":"Strength workout"},"overlapMinutes":0,
                       "kind":"travel","shortMinutes":10,"message":"Design review → Strength workout: 10 min short to get there"}],
         "atRisk":[{"id":"w1","title":"Investor update","dueAt":"@3,17,0@","shortfallMin":90,"source":"jarvis","message":"Investor update at risk: 1.5h short before Thu"}],
         "pending":{"count":1,"items":[{"id":"cs-demo-1","title":"Move 2 workouts to the morning","source":"forma"}]},
         "observance":{"hebrewDate":{"en":"22 Kislev 5787","he":"כ״ב בכסלו תשפ״ז"},"holidays":[],
                       "candleLighting":{"at":"@1,16,19@","local":"16:19"},"havdalah":null,"blocks":[]},
         "nextEvent":{"id":"review","title":"Design review","start":"@0,15,0@","end":"@0,16,0@","ongoing":false,"minutesUntil":42},
         "firstFreeSlot":{"start":"@0,16,0@","end":"@0,18,0@","minutes":120}}
        """)
    }

    static var plan: Any {
        t("""
        {"week":"@YMD,0@","from":"@0,0,0@","to":"@7,0,0@","timeZone":"Asia/Jerusalem",
         "blocks":[
          {"id":"gym-0","title":"Strength workout","start":"@0,18,0@","end":"@0,19,0@","state":"scheduled","pinned":false,"explanation":"Placed after work; 48h since the last session","ruleId":"r-gym","workItemId":null},
          {"id":"deep-1","title":"Deep work","start":"@1,10,0@","end":"@1,12,0@","state":"scheduled","pinned":true,"explanation":"Your best focus hours, before the first meeting","ruleId":"r-deep","workItemId":null},
          {"id":"gym-2","title":"Strength workout","start":"@2,18,0@","end":"@2,19,0@","state":"done","pinned":false,"explanation":"Evening window","ruleId":"r-gym","workItemId":null}],
         "rules":[
          {"id":"r-gym","externalId":"strength","title":"Strength workout","durationMin":60,"perWeek":3,"placedThisWeek":3,"active":true,"source":"forma","priority":2},
          {"id":"r-deep","externalId":"deep","title":"Deep work","durationMin":120,"perWeek":5,"placedThisWeek":4,"active":true,"source":"jarvis","priority":1}],
         "workItems":[
          {"id":"w1","externalId":"inv","title":"Investor update","estimateMin":240,"remainingMin":180,"paddedMin":216,"dueAt":"@3,17,0@","hardDeadline":true,"priority":1,"status":"open","atRisk":true,"shortfallMin":90,"source":"jarvis"},
          {"id":"w2","externalId":"tax","title":"Tax documents","estimateMin":90,"remainingMin":90,"paddedMin":108,"dueAt":"@9,12,0@","hardDeadline":false,"priority":2,"status":"open","atRisk":false,"source":"jarvis"}],
         "atRisk":[],
         "proposals":[{"id":"cs-demo-1","title":"Move 2 workouts to the morning","summary":"Thursday's evening is full.","createdAt":"@NOW@","expiresAt":"@2,9,0@"}]}
        """)
    }

    static var insights: Any {
        t("""
        {"from":"@-7,0,0@","to":"@0,0,0@","timeZone":"Asia/Jerusalem","groupBy":"source","generatedAt":"@NOW@",
         "totals":{"plannedMin":1260,"doneMin":1020,"skippedMin":120,"pendingMin":120,"count":19},
         "groups":[
          {"key":"jarvis","label":"Jarvis","plannedMin":600,"doneMin":540,"skippedMin":60,"pendingMin":0,"count":6},
          {"key":"forma","label":"FORMA","plannedMin":360,"doneMin":300,"skippedMin":60,"pendingMin":0,"count":6},
          {"key":"google","label":"Google","plannedMin":300,"doneMin":180,"skippedMin":0,"pendingMin":120,"count":7}],
         "trend":{"weeks":[
          {"weekStart":"@YMD,-42@","plannedMin":900,"doneMin":700,"skippedMin":120},
          {"weekStart":"@YMD,-35@","plannedMin":960,"doneMin":770,"skippedMin":120},
          {"weekStart":"@YMD,-28@","plannedMin":1020,"doneMin":840,"skippedMin":100},
          {"weekStart":"@YMD,-21@","plannedMin":1080,"doneMin":910,"skippedMin":90},
          {"weekStart":"@YMD,-14@","plannedMin":1140,"doneMin":980,"skippedMin":80},
          {"weekStart":"@YMD,-7@","plannedMin":1260,"doneMin":1020,"skippedMin":120}],
          "averagePlannedMin":1050,"averageDoneMin":880},
         "weekAhead":{"freeMin":1380,"plannedFlexibleMin":540,"busyMin":1100,"overcommitted":false,"days":[
          {"date":"@YMD,0@","freeMin":120,"plannedMin":90,"busyMin":240,"overcommitted":false},
          {"date":"@YMD,1@","freeMin":200,"plannedMin":120,"busyMin":200,"overcommitted":false},
          {"date":"@YMD,2@","freeMin":160,"plannedMin":60,"busyMin":300,"overcommitted":false},
          {"date":"@YMD,3@","freeMin":20,"plannedMin":120,"busyMin":420,"overcommitted":true},
          {"date":"@YMD,4@","freeMin":300,"plannedMin":0,"busyMin":60,"overcommitted":false},
          {"date":"@YMD,5@","freeMin":360,"plannedMin":60,"busyMin":0,"overcommitted":false},
          {"date":"@YMD,6@","freeMin":220,"plannedMin":90,"busyMin":180,"overcommitted":false}]}}
        """)
    }

    static var weekly: Any {
        t("""
        {"weekStart":"@YMD,-7@","weekEnd":"@YMD,-1@","headlines":["You did 17 of 19 planned hours (89%).","Workouts: 3 of 3, a full week.","Most skipped: Deep work on Tuesday."],
         "totals":{"plannedMin":1140,"doneMin":1020,"skippedMin":120,"pendingMin":0,"count":19}}
        """)
    }

    static var links: Any {
        t("""
        [{"id":"bl-1","token":"\(String(repeating: "x", count: 43))","title":"Intro call","durationMin":30,"windowDays":14,"bufferBeforeMin":10,
          "bufferAfterMin":10,"dailyCap":3,"minNoticeHours":12,"active":true,"expiresAt":null,"calendarId":null,"createdAt":"@-3,10,0@","bookings":4}]
        """)
    }

    static var webhooks: Any {
        t("""
        [{"id":"wh-1","clientId":"c1","url":"https://forma.example/hooks/chronos","events":["flex.placed","changeset.applied"],"active":true,"failureCount":0,"client":{"project":"forma","name":"FORMA"}},
         {"id":"wh-2","clientId":"c2","url":"https://jarvis.example/hooks/chronos","events":["changeset.*","event.starting_soon"],"active":true,"failureCount":2,"client":{"project":"jarvis","name":"Jarvis"}}]
        """)
    }

    static var settings: Any {
        t("""
        {"timeZone":"Asia/Jerusalem","homeLocation":"Tel Aviv","planner":{"paddingPct":20,"preferenceWindows":[
          {"name":"workouts","ranges":[{"start":"06:30","end":"08:00"},{"start":"18:00","end":"20:00"}]},
          {"name":"deep work","days":["sun","mon","tue","wed","thu"],"ranges":[{"start":"09:00","end":"12:00"}]}]}}
        """)
    }

    static var status: Any { t(#"{"connected":true,"accounts":[{"email":"owner@example.com"}],"lastSyncedAt":"@0,0,0@"}"#) }

    static var parse: Any {
        t(#"{"kind":"event","title":"Coffee with Dana","start":"@1,10,0@","end":"@1,11,0@","allDay":false,"confidence":0.9,"source":"rules"}"#)
    }

    static func answer(method: String, path: String, query: String) -> (Int, Data) {
        func json(_ v: Any, _ status: Int = 200) -> (Int, Data) { (status, (try? JSONSerialization.data(withJSONObject: v)) ?? Data("null".utf8)) }
        let q = Dictionary(uniqueKeysWithValues: query.split(separator: "&").compactMap { pair -> (String, String)? in
            let p = pair.split(separator: "=", maxSplits: 1).map(String.init)
            return p.count == 2 ? (p[0], p[1].removingPercentEncoding ?? p[1]) : nil
        })
        switch (method, path) {
        case ("POST", "/ui-api/auth/login"), ("POST", "/ui-api/auth/logout"): return (204, Data())
        case ("GET", "/ui-api/calendars"): return json(calendars)
        case ("GET", "/ui-api/status"): return json(status)
        case ("GET", "/ui-api/events"):
            let from = ISO.date(q["from"]) ?? .distantPast, to = ISO.date(q["to"]) ?? .distantFuture
            return json(events.filter { e in
                let s = (e["allDay"] as? Bool == true ? ISO.allDayLocal(e["start"] as! String) : ISO.date(e["start"] as? String)) ?? .distantPast
                let en = (e["allDay"] as? Bool == true ? ISO.allDayLocal(e["end"] as! String) : ISO.date(e["end"] as? String)) ?? .distantPast
                return s < to && en > from
            })
        case ("GET", "/ui-api/changesets/overlay"): return json(overlay(ISO.date(q["from"]) ?? .distantPast, ISO.date(q["to"]) ?? .distantFuture))
        case ("GET", "/ui-api/changesets"): return json(q["status"] == "DRAFT" ? pending : [])
        case ("POST", "/ui-api/changesets"): return json((pending as? [Any])?.first ?? NSNull(), 201)
        case ("GET", "/ui-api/brief"): return json(brief)
        case ("GET", "/ui-api/plan"): return json(plan)
        case ("GET", "/ui-api/insights"): return json(insights)
        case ("GET", "/ui-api/insights/weekly"): return json(weekly)
        case ("GET", "/ui-api/booking-links"): return json(links)
        case ("GET", "/ui-api/webhooks"): return json(webhooks)
        case ("GET", "/ui-api/settings"): return json(settings)
        case ("POST", "/ui-api/parse"): return json(parse)
        case ("POST", "/ui-api/events"):
            return json(event("new-\(Int(Date().timeIntervalSince1970))", "New event", at(1, 10), at(1, 11)), 201)
        default:
            if path.hasPrefix("/ui-api/events/"), let e = events.first(where: { "/ui-api/events/\($0["id"] as! String)" == path }) { return json(e) }
            return json(["ok": true])
        }
    }
}
