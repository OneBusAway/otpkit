/*
 * Copyright (C) Open Transit Software Foundation
 *
 * Licensed under the Apache License, Version 2.0 (the "License");
 * you may not use this file except in compliance with the License.
 * You may obtain a copy of the License at
 *
 *      http://www.apache.org/licenses/LICENSE-2.0
 *
 * Unless required by applicable law or agreed to in writing, software
 * distributed under the License is distributed on an "AS IS" BASIS,
 * WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
 * See the License for the specific language governing permissions and
 * limitations under the License.
 */

import CoreLocation
import Foundation
import Testing
@testable import OTPKit

@Suite("Service alerts: reading, cleaning and combining")
struct ServiceAlertTests {

    private let tripStart = Date(timeIntervalSince1970: 1_785_340_000)

    private let detour = ServiceAlert(id: "a1", header: "Detour on 3rd Ave", details: "Use stops on 2nd Ave.", severity: .severe)
    private let closedStop = ServiceAlert(id: "a2", header: "Stop closed", details: "Use the next stop.", severity: .warning)
    private let elevator = ServiceAlert(id: "a3", header: "Elevator out", details: nil, severity: .info)

    private var planRequest: TripPlanRequest {
        TripPlanRequest(
            origin: CLLocationCoordinate2D(latitude: 47.6105, longitude: -122.3381),
            destination: CLLocationCoordinate2D(latitude: 47.6370, longitude: -122.3570),
            date: tripStart,
            time: tripStart
        )
    }

    /// A bus leg when `route` is set, else a walk. `flagsTransit: false` leaves out
    /// `transitLeg`, as an OTP 1 server can.
    private func leg(route: String?, start: TimeInterval, alerts: [ServiceAlert], flagsTransit: Bool = true) -> Leg {
        let transit = route != nil
        return Leg(
            startTime: tripStart.addingTimeInterval(start), endTime: tripStart.addingTimeInterval(start + 600),
            mode: transit ? "BUS" : "WALK", routeType: transit ? .bus : nil, routeColor: nil, routeTextColor: nil,
            route: route, agencyName: nil,
            from: Place(name: "A", lon: -122.31, lat: 47.55, vertexType: "STOP"),
            to: Place(name: "B", lon: -122.32, lat: 47.58, vertexType: "STOP"),
            legGeometry: LegGeometry(points: "AA@@", length: 4),
            distance: 3000, transitLeg: flagsTransit ? transit : nil, duration: 600, realTime: false,
            streetNames: nil, pathway: nil, steps: nil, headsign: nil, intermediateStops: nil,
            alerts: alerts
        )
    }

    private func itinerary(_ legs: [Leg]) -> Itinerary {
        Itinerary(
            duration: 600 * legs.count, startTime: tripStart, endTime: tripStart.addingTimeInterval(Double(600 * legs.count)),
            walkTime: 0, transitTime: 600 * legs.count, waitingTime: 0, walkDistance: 0,
            walkLimitExceeded: false, elevationLost: 0, elevationGained: 0, transfers: 0, legs: legs
        )
    }

    // MARK: - GraphQL (OTP 2.x)

    @Test("The GraphQL query asks for each leg's alerts with only the fields every server has")
    func graphQLQueryAsksForAlerts() async throws {
        let loader = MockDataLoader()
        loader.mockResponse(data: Fixtures.loadData(file: "graphql_plan_alerts.json"))
        let service = GraphQLAPIService(baseURL: URL(string: "https://otp.example.com/otp/")!, dataLoader: loader)

        _ = try await service.fetchPlan(planRequest)

        let body = try #require(loader.lastRequest?.httpBody)
        let payload = try #require(try JSONSerialization.jsonObject(with: body) as? [String: Any])
        let query = try #require(payload["query"] as? String)
        #expect(query.contains("alerts { id alertHeaderText alertDescriptionText alertUrl alertSeverityLevel }"))
    }

    @Test("A live Puget Sound plan puts route 13's detour on its bus leg and nothing on the walks")
    func graphQLAlertsDecode() async throws {
        let loader = MockDataLoader()
        loader.mockResponse(data: Fixtures.loadData(file: "graphql_plan_alerts.json"))
        let service = GraphQLAPIService(baseURL: URL(string: "https://otp.example.com/otp/")!, dataLoader: loader)

        let itinerary = try #require(try await service.fetchPlan(planRequest).plan?.itineraries.first)
        let legs = itinerary.legs
        #expect(legs.map(\.mode) == ["WALK", "BUS", "WALK"])
        #expect(legs[0].alerts.isEmpty)
        #expect(legs[2].alerts.isEmpty)

        let alert = try #require(legs[1].alerts.first)
        #expect(legs[1].alerts.count == 1)
        #expect(alert.id == "QWxlcnQ6a2NtOjEwMTIwOA")
        #expect(alert.header?.hasPrefix("Central Seattle - Route 13 is not serving stops north of W Mercer St") == true)
        // CRLF line breaks become plain newlines; an "&" that is not an entity stays.
        #expect(alert.details == "Affected stops:\nStop #2690 1st Ave N & Mercer St (NB)\nStop #2710 Queen Anne Ave N & Aloha St (NB)")
        #expect(alert.url?.absoluteString == "https://kingcounty.gov/en/dept/metro/routes-and-service/schedules-and-maps/013.html#route-map")
        #expect(alert.severity == .severe)
        #expect(itinerary.serviceAlerts == [alert])
    }

    /// The Puget Sound plan with `errors` set and, when `nullAlert` is true, a null
    /// before the bus leg's alert: what OTP 2.0 to 2.3 send when one of a leg's alerts
    /// has no description.
    private func plan(nullAlert: Bool, errors: [[String: Any]]) throws -> Data {
        try plan(errors: errors) { nullAlert ? [NSNull()] + $0 : $0 }
    }

    /// The Puget Sound plan with the bus leg's alerts replaced by `busAlerts(fixtureAlerts)`.
    private func plan(errors: [[String: Any]] = [], busAlerts: ([Any]) throws -> Any) throws -> Data {
        var root = try #require(try JSONSerialization.jsonObject(
            with: Fixtures.loadData(file: "graphql_plan_alerts.json")
        ) as? [String: Any])
        var data = try #require(root["data"] as? [String: Any])
        var plan = try #require(data["plan"] as? [String: Any])
        var itineraries = try #require(plan["itineraries"] as? [[String: Any]])
        var legs = try #require(itineraries[0]["legs"] as? [[String: Any]])
        let alerts = try #require(legs[1]["alerts"] as? [Any])
        legs[1]["alerts"] = try busAlerts(alerts)
        itineraries[0]["legs"] = legs
        plan["itineraries"] = itineraries
        data["plan"] = plan
        root["data"] = data
        root["errors"] = errors
        return try JSONSerialization.data(withJSONObject: root)
    }

    @Test("An error about one of a leg's alerts costs only that alert, not the plan")
    func alertErrorKeepsThePlan() async throws {
        let loader = MockDataLoader()
        loader.mockResponse(data: try plan(nullAlert: true, errors: [[
            "message": "Exception while fetching data (/plan/itineraries[0]/legs[1]/alerts[0]/alertDescriptionText)",
            "path": ["plan", "itineraries", 0, "legs", 1, "alerts", 0, "alertDescriptionText"]
        ]]))
        let service = GraphQLAPIService(baseURL: URL(string: "https://otp.example.com/otp/")!, dataLoader: loader)

        let legs = try #require(try await service.fetchPlan(planRequest).plan?.itineraries.first?.legs)
        #expect(legs.map(\.mode) == ["WALK", "BUS", "WALK"])
        #expect(legs[1].alerts.map(\.id) == ["QWxlcnQ6a2NtOjEwMTIwOA"])
    }

    @Test("Any other error still fails the plan: another path, no path, or a path that cannot be read", arguments: [
        #"{"message": "Boom", "path": ["plan", "itineraries", 0, "legs", 1, "route"]}"#,
        #"{"message": "Boom"}"#,
        #"{"message": "Boom", "path": [{"field": "alerts"}]}"#
    ])
    func otherErrorsFailThePlan(errorJSON: String) async throws {
        let error = try #require(try JSONSerialization.jsonObject(with: Data(errorJSON.utf8)) as? [String: Any])
        let loader = MockDataLoader()
        loader.mockResponse(data: try plan(nullAlert: false, errors: [error]))
        let service = GraphQLAPIService(baseURL: URL(string: "https://otp.example.com/otp/")!, dataLoader: loader)

        await #expect(throws: OTPKitError.apiError("Boom")) {
            try await service.fetchPlan(planRequest)
        }
    }

    @Test("An alert that can't be read costs only that alert, not the leg's other alerts or the plan")
    func unreadableGraphQLAlert() async throws {
        let unreadable = try JSONSerialization.jsonObject(with: Data(#"{"id": "bad", "alertHeaderText": 42}"#.utf8))
        let loader = MockDataLoader()
        loader.mockResponse(data: try plan { [unreadable] + $0 })
        let service = GraphQLAPIService(baseURL: URL(string: "https://otp.example.com/otp/")!, dataLoader: loader)

        let legs = try #require(try await service.fetchPlan(planRequest).plan?.itineraries.first?.legs)
        #expect(legs.map(\.mode) == ["WALK", "BUS", "WALK"])
        #expect(legs[1].alerts.map(\.id) == ["QWxlcnQ6a2NtOjEwMTIwOA"])
    }

    @Test("Alerts that are not a list read as no alerts, and the plan still decodes", arguments: [
        #""not a list""#,
        #"{"id": "a1"}"#,
        "42"
    ])
    func graphQLAlertsNotAList(alertsJSON: String) async throws {
        let notAList = try JSONSerialization.jsonObject(with: Data(alertsJSON.utf8), options: .fragmentsAllowed)
        let loader = MockDataLoader()
        loader.mockResponse(data: try plan { _ in notAList })
        let service = GraphQLAPIService(baseURL: URL(string: "https://otp.example.com/otp/")!, dataLoader: loader)

        let legs = try #require(try await service.fetchPlan(planRequest).plan?.itineraries.first?.legs)
        #expect(legs.map(\.mode) == ["WALK", "BUS", "WALK"])
        #expect(legs[1].alerts.isEmpty)
    }

    @Test("A lossy list keeps every element it can read, in order, past the ones it can't")
    func lossyList() throws {
        func ints(_ json: String) throws -> [Int] {
            try JSONDecoder().decode(LossyList<Int>.self, from: Data(json.utf8)).elements
        }
        #expect(try ints(#"[1, "two", null, 3, {"four": 4}, 5]"#) == [1, 3, 5])
        #expect(try ints(#"["one", 2]"#) == [2])
        #expect(try ints("[]") == [])
        #expect(try ints(#"{"one": 1}"#) == [])
    }

    @Test("A severity OTP adds later reads as unknown, and a missing one stays nil")
    func severityFromWire() {
        func severity(_ level: String?) -> ServiceAlert.Severity? {
            ServiceAlert(wireID: nil, headerText: "Header", descriptionText: nil, urlString: nil, severityLevel: level).severity
        }
        #expect(severity("SEVERE") == .severe)
        #expect(severity("WARNING") == .warning)
        #expect(severity("INFO") == .info)
        #expect(severity("UNKNOWN_SEVERITY") == .unknown)
        #expect(severity("CATASTROPHIC") == .unknown)
        #expect(severity(nil) == nil)
    }

    // MARK: - REST

    @Test("A live Adelaide REST plan carries two alerts on its bus leg, with the HTML turned to text")
    func restAlertsDecode() async throws {
        let loader = MockDataLoader()
        loader.mockResponse(data: Fixtures.loadData(file: "otp_plan_alerts_rest.json"))
        let service = RestAPIService(baseURL: URL(string: "https://otp.example.com/otp/")!, dataLoader: loader)

        let itineraries = try #require(try await service.fetchPlan(planRequest).plan?.itineraries)
        #expect(itineraries.count == 2)
        // The walk-only itinerary has no alerts at all.
        #expect(itineraries[0].serviceAlerts.isEmpty)

        let bus = itineraries[1].legs[1]
        #expect(bus.mode == "BUS")
        #expect(bus.alerts.count == 2)

        let stopClosure = bus.alerts[0]
        #expect(stopClosure.id == nil)
        #expect(stopClosure.severity == nil)
        #expect(stopClosure.header == "Stop closure - Stop Z2 King William Road - From Friday 31 October")
        #expect(stopClosure.details == """
            Due to building works, Stop Z2 King William Road will be closed from first service Friday 31 October until further notice.

            Bus services will use Stop Y2 King William Street as an alternative stop.
            """)
        #expect(stopClosure.url?.host() == "www.adelaidemetro.com.au")

        let timetables = try #require(bus.alerts.last?.details)
        #expect(timetables.hasPrefix("To provide faster journeys during the summer school holidays"))
        #expect(timetables.contains("schedule.\n\nPassenger impacts:\n\nTo city:\nPassengers can expect"))
        #expect(!timetables.contains("<"))
        #expect(!timetables.contains("&nbsp;"))
    }

    @Test("An alert that can't be read is dropped alone, and the rest of the plan still decodes", arguments: [
        (#"[{"alertHeaderText": 42}, {"alertHeaderText": "Detour"}, {"alertHeaderText": "Stop closed"}]"#, ["Detour", "Stop closed"]),
        (#"[{"alertHeaderText": 42}]"#, []),
        (#""not a list""#, [])
    ])
    func unreadableAlertsKeepThePlan(alertsJSON: String, headers: [String]) throws {
        var response = try #require(try JSONSerialization.jsonObject(
            with: Fixtures.loadData(file: "otp_response_success.json")
        ) as? [String: Any])
        var plan = try #require(response["plan"] as? [String: Any])
        var itineraries = try #require(plan["itineraries"] as? [[String: Any]])
        var legs = try #require(itineraries[0]["legs"] as? [[String: Any]])
        legs[0]["alerts"] = try JSONSerialization.jsonObject(with: Data(alertsJSON.utf8), options: .fragmentsAllowed)
        itineraries[0]["legs"] = legs
        plan["itineraries"] = itineraries
        response["plan"] = plan

        let data = try JSONSerialization.data(withJSONObject: response)
        let decoded = try JSONDecoder.otpDecoder().decode(OTPResponse.self, from: data)

        let decodedLegs = try #require(decoded.plan?.itineraries.first?.legs)
        #expect(decodedLegs.count == legs.count)
        #expect(decodedLegs[0].alerts.map(\.header) == headers)
    }

    @Test("Links other than http and https are dropped")
    func onlyWebLinks() {
        func url(_ string: String?) -> URL? {
            ServiceAlert(wireID: nil, headerText: "Header", descriptionText: nil, urlString: string, severityLevel: nil).url
        }
        #expect(url("https://example.com/alerts/1")?.absoluteString == "https://example.com/alerts/1")
        #expect(url("  http://example.com/a  ")?.absoluteString == "http://example.com/a")
        #expect(url("javascript:alert(1)") == nil)
        #expect(url("ftp://example.com/file") == nil)
        #expect(url("tel:5551234") == nil)
        #expect(url("not a link") == nil)
        #expect(url("") == nil)
        #expect(url(nil) == nil)
    }

    @Test("An alert a host makes keeps only an http or https link too")
    func hostAlertsKeepOnlyWebLinks() {
        func url(_ string: String) -> URL? {
            ServiceAlert(header: "Header", details: nil, url: URL(string: string)).url
        }
        #expect(url("https://example.com/alerts/1")?.absoluteString == "https://example.com/alerts/1")
        #expect(url("HTTP://example.com/a")?.absoluteString == "HTTP://example.com/a")
        #expect(url("javascript:alert(1)") == nil)
        #expect(url("tel:5551234") == nil)
        #expect(url("https:///no-host") == nil)
    }

    @Test("An alert with no text is dropped, and one with only details is titled by its first line")
    func emptyAlertsAndTitles() {
        let empty = ServiceAlert(wireID: nil, headerText: "  ", descriptionText: "<p></p>", urlString: "https://example.com", severityLevel: nil)
        let detailsOnly = ServiceAlert(wireID: nil, headerText: nil, descriptionText: "<p>Stop moved</p><p>Use the stop across the street.</p>", urlString: nil, severityLevel: nil)

        #expect(empty.header == nil && empty.details == nil)
        #expect(ServiceAlert.cleaned([empty, detailsOnly]) == [detailsOnly])
        #expect(detailsOnly.title == "Stop moved")
        #expect(detour.title == "Detour on 3rd Ave")
    }

    @Test("An alert written out reads back the same")
    func roundTrip() throws {
        let alert = ServiceAlert(id: "a1", header: "Detour", details: "Line one\nLine two", url: URL(string: "https://example.com/a"), severity: .severe)
        #expect(try Fixtures.roundtripCodable(type: ServiceAlert.self, model: alert) == alert)
    }

    @Test("Text that looks like markup or an entity, and line breaks, read back the same")
    func roundTripMarkupShapedText() throws {
        let alert = ServiceAlert(
            header: "Use <A> or <b>B</b> & not &amp; or &lt;",
            details: "Fares < $2 > before\nLine two <br> stays\n\nAfter a gap &copy;"
        )
        #expect(try Fixtures.roundtripCodable(type: ServiceAlert.self, model: alert) == alert)

        let written = try #require(String(data: JSONEncoder().encode(alert), encoding: .utf8))
        #expect(written.contains("Use &lt;A&gt; or &lt;b&gt;B&lt;\\/b&gt; &amp; not &amp;amp; or &amp;lt;"))
    }

    // MARK: - Plain text

    @Test("Paragraphs, divs and line breaks become lines, and other tags go")
    func blockTags() {
        #expect(PlainText.from(html: "<div><p>First <strong>bold</strong> line.</p><p>Second<br>third<br/>fourth</p></div>")
                == "First bold line.\n\nSecond\nthird\nfourth")
    }

    @Test("List items become bulleted lines")
    func listItems() {
        #expect(PlainText.from(html: "Affected:<ul><li>Stop 1</li><li>Stop 2</li></ul>") == "Affected:\n\n• Stop 1\n\n• Stop 2")
    }

    @Test("Entities are decoded once, and an unknown one is left as written")
    func entities() {
        #expect(PlainText.from(html: "<p>Fares &amp; passes&nbsp;&#8211; it&#39;s &#x2019;free&#x2019; &bogus; &amp;lt;</p>")
                == "Fares & passes \u{2013} it's \u{2019}free\u{2019} &bogus; &lt;")
    }

    @Test("A control character reference is left as written")
    func controlReference() {
        #expect(PlainText.from(html: "<p>a&#0;b&#x7;c</p>") == "a&#0;b&#x7;c")
    }

    @Test("Scripts, styles and comments are removed with their contents")
    func scriptsAndStyles() {
        #expect(PlainText.from(html: "<style>p { color: red }</style><p>Detour</p><script>alert('x')</script><!-- note -->")
                == "Detour")
    }

    @Test("A comment goes even when the text has no tags, and the text keeps its line breaks")
    func commentInPlainText() {
        #expect(PlainText.from(html: "Detour on 3rd Ave<!-- ops: ref 4471 -->\nUse 2nd Ave.") == "Detour on 3rd Ave\nUse 2nd Ave.")
        #expect(PlainText.from(html: "Line one<!-- a <b>tag</b>\nin a note -->\nLine two") == "Line one\nLine two")
    }

    @Test("Plain text keeps its line breaks and any < that does not open a tag")
    func plainTextPassesThrough() {
        #expect(PlainText.from(html: "Fares < $2 today\r\nStop #2690\r\n\r\n\r\n\r\nStop #2710") == "Fares < $2 today\nStop #2690\n\nStop #2710")
    }

    @Test("Literal angle-bracketed route labels stay intact in plain-text alerts")
    func literalAngleBracketLabelPreserved() {
        #expect(PlainText.from(html: "Board <Express> at bay 4") == "Board <Express> at bay 4")
        #expect(PlainText.from(html: "Board <Express> at bay 4\nCheck signs.") == "Board <Express> at bay 4\nCheck signs.")
        #expect(PlainText.from(html: "Board <a-line> at bay 4") == "Board <a-line> at bay 4")
    }

    @Test("In markup, the source's own newlines and runs of spaces are just spaces")
    func markupWhitespace() {
        #expect(PlainText.from(html: "<p>Buses will\n   use   the\talternate stop.</p>") == "Buses will use the alternate stop.")
    }

    @Test("Line breaks with attributes keep their break")
    func lineBreaksWithAttributes() {
        #expect(PlainText.from(html: "A<br>B") == "A\nB")
        #expect(PlainText.from(html: #"A<br class="line">B"#) == "A\nB")
        #expect(PlainText.from(html: "<p>A<break>B</p>") == "AB")
        #expect(PlainText.from(html: "<p>A<br-x>B</p>") == "AB")
    }

    @Test("Preformatted blocks keep their source newlines")
    func preformattedLineBreaks() {
        #expect(PlainText.from(html: "<p>Temp\nschedule:</p><pre>10:00 Stop A\n10:15 Stop B</pre>")
                == "Temp schedule:\n\n10:00 Stop A\n10:15 Stop B")
    }

    @Test("Quoted greater-than signs inside attributes stay inside the tag")
    func quotedGreaterThanInAttribute() {
        #expect(PlainText.from(html: #"<span title="A > B">Detour</span>"#) == "Detour")
        #expect(PlainText.from(html: "<span title='A > B'>Detour</span>") == "Detour")
    }

    @Test("Custom tag names with periods are stripped without matching shorter tag names")
    func tagNamesWithPeriods() {
        #expect(PlainText.from(html: "<p><otp-alert.v2>Detour</otp-alert.v2></p>") == "Detour")
        #expect(PlainText.from(html: "<p>A<br.v2>B</p>") == "AB")
        #expect(PlainText.from(html: "<p>A<p.v2>B</p.v2></p>") == "AB")
    }

    @Test("Form feed acts as whitespace at tag boundaries and before attribute quotes")
    func formFeedTagBoundary() {
        #expect(PlainText.from(html: "A<br\u{000C}class=\"line\">B") == "A\nB")
        #expect(PlainText.from(html: "<span\u{000C}title=\u{000C}\"A > B\">Detour</span>") == "Detour")
    }

    @Test("Unterminated attribute quotes fall back to the first greater-than sign")
    func unterminatedQuotedAttribute() {
        #expect(PlainText.from(html: #"<span title="x>Detour"#) == "Detour")
        #expect(PlainText.from(html: #"<span title="x>Detour</span>"#) == "Detour")
        #expect(PlainText.from(html: "<span title='x>Detour</span>") == "Detour")
        #expect(PlainText.from(html: #"<span title="A > B" data-x="unclosed>Detour</span>"#) == "Detour")
        #expect(PlainText.from(html: #"<p>Text</p><span title="unclosed"#) == "Text\n<span title=\"unclosed")
    }

    @Test("Adjacent table cells stay separated")
    func tableCellsStaySeparated() {
        #expect(PlainText.from(html: "<table><tr><td>Route 7</td><td>Cancelled</td></tr></table>") == "Route 7 Cancelled")
        #expect(PlainText.from(html: "<table><tr><th>Route</th><th>Status</th></tr><tr><td>7</td><td>Cancelled</td></tr></table>")
                == "Route Status\n\n7 Cancelled")
    }

    @Test("Semantic sectioning elements keep paragraph boundaries")
    func semanticBlockBoundaries() {
        #expect(PlainText.from(html: "<section>North</section><section>South</section>")
                == PlainText.from(html: "<div>North</div><div>South</div>"))
        #expect(PlainText.from(html: "<article>North</article><article>South</article>") == "North\n\nSouth")
        #expect(PlainText.from(html: "<address>North</address><address>South</address>") == "North\n\nSouth")
    }

    // MARK: - Deduplication and merging

    @Test("Alerts with the same id are one alert, the first one seen")
    func dedupeByID() {
        let reworded = ServiceAlert(id: "a1", header: "Detour (updated)", details: nil)
        #expect(ServiceAlert.deduplicated([detour, closedStop, reworded]) == [detour, closedStop])
    }

    @Test("Alerts without ids match on their text and link")
    func dedupeByContent() {
        let first = ServiceAlert(header: "Stop closure", details: "Use Stop Y2.", url: URL(string: "https://example.com/z2"))
        let same = ServiceAlert(header: "Stop closure", details: "Use Stop Y2.", url: URL(string: "https://example.com/z2"))
        let otherLink = ServiceAlert(header: "Stop closure", details: "Use Stop Y2.", url: URL(string: "https://example.com/z3"))

        #expect(ServiceAlert.deduplicated([first, same, otherLink]) == [first, otherLink])
    }

    @Test("An itinerary's alerts are its transit legs' alerts, each once, in leg order")
    func itineraryAlerts() {
        let trip = itinerary([
            leg(route: nil, start: 0, alerts: [ServiceAlert(header: "Unpaved surface", details: nil)]),
            leg(route: "40", start: 600, alerts: [closedStop, detour]),
            leg(route: "E Line", start: 1200, alerts: [detour, elevator])
        ])
        #expect(trip.serviceAlerts == [closedStop, detour, elevator])
        #expect(itinerary([leg(route: "40", start: 0, alerts: [])]).serviceAlerts.isEmpty)
    }

    @Test("Merging two legs of one ride keeps both legs' alerts, each once")
    func mergeKeepsAlerts() {
        let first = leg(route: "40", start: 0, alerts: [detour])
        let second = leg(route: "40", start: 600, alerts: [detour, closedStop])

        #expect(Leg.mergeLegs(leg1: first, leg2: second).alerts == [detour, closedStop])

        let merged = itinerary([first, second]).relevantLegs
        #expect(merged.count == 1)
        #expect(merged.first?.alerts == [detour, closedStop])
    }

    @Test("Only a transit ride's alerts are shown; a walk leg's, which can be street notes, are not")
    func onlyTransitLegs() {
        let streetNote = ServiceAlert(header: "Unpaved surface", details: nil)
        let walk = leg(route: nil, start: 0, alerts: [streetNote])
        #expect(walk.alerts == [streetNote])
        #expect(walk.serviceAlerts.isEmpty)
        #expect(ServiceAlertStyle.style(for: itinerary([walk]).serviceAlerts) == nil)

        #expect(leg(route: "40", start: 0, alerts: [detour]).serviceAlerts == [detour])
        // A bus leg from a server that sends no transitLeg flag is still a transit ride.
        #expect(leg(route: "40", start: 0, alerts: [detour], flagsTransit: false).serviceAlerts == [detour])
    }

    // MARK: - The badge rule

    @Test("No alerts, no badge")
    func noBadge() {
        #expect(ServiceAlertStyle.style(for: []) == nil)
    }

    @Test("Any severe alert makes the badge severe")
    func severeWins() {
        #expect(ServiceAlertStyle.style(for: [elevator, closedStop, detour]) == .severe)
        #expect(ServiceAlertStyle.style(for: [ServiceAlert(header: "REST", details: nil), detour]) == .severe)
    }

    @Test("The badge is info only when every alert is info")
    func infoOnlyWhenAllInfo() {
        let anotherInfo = ServiceAlert(id: "a4", header: "Bike racks full", details: nil, severity: .info)
        #expect(ServiceAlertStyle.style(for: [elevator, anotherInfo]) == .info)
        #expect(ServiceAlertStyle.style(for: [elevator, closedStop]) == .warning)
    }

    @Test("The most serious alert comes first, and alerts of one rank keep their order")
    func mostSeriousFirst() {
        let rest = ServiceAlert(header: "REST", details: nil)
        let unknown = ServiceAlert(header: "Notice", details: nil, severity: .unknown)
        let bridge = ServiceAlert(id: "a5", header: "Bridge closed", details: nil, severity: .severe)
        #expect(ServiceAlert.mostSeriousFirst([elevator, closedStop, rest, detour, unknown, bridge])
            == [detour, bridge, closedStop, rest, unknown, elevator])
        #expect(ServiceAlert.mostSeriousFirst([]).isEmpty)
    }

    @Test("REST alerts, which carry no severity, and unknown severities read as warnings")
    func warningOtherwise() {
        let unknown = ServiceAlert(header: "Notice", details: nil, severity: .unknown)
        #expect(ServiceAlertStyle.style(for: [ServiceAlert(header: "REST", details: nil)]) == .warning)
        #expect(ServiceAlertStyle.style(for: [unknown]) == .warning)
        #expect(ServiceAlertStyle.style(for: [elevator, unknown]) == .warning)
    }
}
