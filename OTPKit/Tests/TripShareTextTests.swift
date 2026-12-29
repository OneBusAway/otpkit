//
//  TripShareTextTests.swift
//  OTPKitTests
//
//  Copyright © Open Transit Software Foundation
//  This source code is licensed under the Apache 2.0 license found in the
//  LICENSE file in the root directory of this source tree.
//

import CoreLocation
import Foundation
import Testing
@testable import OTPKit

/// The text a rider sends for a trip. The runner's language is English, like the rest of
/// this target's string checks; times and distances come from the formatters the
/// directions use, so these hold in any region and zone.
@Suite("Trip share text")
struct TripShareTextTests {

    @Test("A trip reads as its name, day, times, then one numbered step per leg")
    func wholeText() {
        let walk = Self.leg("WALK", Self.place("Home"), Self.stop("Pine St & 3rd Ave", id: "1_100"), at: 0, minutes: 5)
        let bus = Self.leg("BUS", Self.stop("Pine St & 3rd Ave", id: "1_100"), Self.stop("Westlake", id: "1_200"),
                           at: 7, minutes: 13, route: "8", headsign: "Downtown")
        let last = Self.leg("WALK", Self.stop("Westlake", id: "1_200"), Self.place("Destination"), at: 20, minutes: 3)
        let share = Self.share(from: "Home", to: "Airport", [walk, bus, last])

        let time = Formatters.formatDateToTime
        #expect(share.title == "Home to Airport")
        #expect(share.text == """
            Home to Airport
            \(Formatters.formatTripDates(from: walk.startTime, to: last.endTime))
            Leave at \(time(walk.startTime)) · Arrive \(time(last.endTime))

            1. Walk \(Formatters.formatDistance(400)) to Pine St & 3rd Ave · About 5 minutes
            2. Bus 8 at \(time(bus.startTime)) · Toward Downtown
               Get off at Westlake · \(time(bus.endTime))
            3. Walk \(Formatters.formatDistance(400)) to Airport · About 3 minutes

            Times can change. Check them again before you go.
            """)
        // Nothing the screen doesn't show: no stop IDs, no coordinates.
        #expect(!share.text.contains("1_100") && !share.text.contains("47.6"))
    }

    @Test("A ride that continues on the same route is one step, to where the rider gets off")
    func sameRouteContinuation() {
        let first = Self.leg("BUS", Self.stop("A", id: "1_1"), Self.stop("B", id: "1_2"), at: 0, minutes: 10, route: "8")
        let second = Self.leg("BUS", Self.stop("B", id: "1_2"), Self.stop("C", id: "1_3"), at: 10, minutes: 10, route: "8")
        let text = Self.share(from: "Home", to: "Work", [first, second]).text

        #expect(text.contains("1. Bus 8 at"))
        #expect(text.contains("Get off at C"))
        #expect(!text.contains("Get off at B") && !text.contains("\n2. "))
    }

    @Test("A change of route at the stop where the rider got off doesn't name the stop again")
    func routeChangeAtSameStop() {
        let first = Self.leg("BUS", Self.stop("A", id: "1_1"), Self.stop("B", id: "1_2"), at: 0, minutes: 10, route: "8")
        let second = Self.leg("BUS", Self.stop("B", id: "1_2"), Self.stop("C", id: "1_3"), at: 10, minutes: 10, route: "9")
        let steps = Self.share(from: "Home", to: "Work", [first, second]).text.components(separatedBy: "\n")

        // The first ride's stop is named: no step before it says where it is.
        #expect(steps.contains("   At A"))
        #expect(steps.contains { $0.hasPrefix("2. Bus 9 at") })
        #expect(!steps.contains("   At B"))
    }

    @Test("A ride after a walk the directions leave out names its stop")
    func boardingStopAfterDroppedWalk() {
        let first = Self.leg("RAIL", Self.stop("A", id: "1_1"), Self.stop("Westlake Bay A", id: "1_2"), at: 0, minutes: 10, route: "1 Line")
        let shortWalk = Self.leg("WALK", Self.stop("Westlake Bay A", id: "1_2"), Self.stop("Westlake Bay C", id: "1_3"), at: 10, minutes: 0.5)
        let second = Self.leg("BUS", Self.stop("Westlake Bay C", id: "1_3"), Self.stop("C", id: "1_4"), at: 12, minutes: 10, route: "9")
        let text = Self.share(from: "Home", to: "Work", [first, shortWalk, second]).text

        #expect(text.contains("Train 1 Line at"))
        #expect(text.contains("   At Westlake Bay C"))
    }

    @Test("A rental bike rides to its dock; a rental of another kind falls back to its mode")
    func rentals() {
        let toBike = Self.leg("WALK", Self.place("Home"), Self.dock("Default vehicle type"), at: 0, minutes: 3)
        let ride = Self.leg("BICYCLE", Self.dock("Default vehicle type"), Self.dock("Pine St & 9th Ave"),
                            at: 3, minutes: 12, rented: true, distance: 2100)
        let scooter = Self.leg("SCOOTER", Self.dock("Pine St & 9th Ave"), Self.dock("Pike Place"), at: 15, minutes: 6, rented: true)
        let text = Self.share(from: "Home", to: "Market", [toBike, ride, scooter]).text

        #expect(text.contains("to rental bike · About 3 minutes"))
        #expect(text.contains("2. Ride rental bike to Pine St & 9th Ave · \(Formatters.formatDistance(2100)), about 12 minutes"))
        #expect(text.contains("3. Scooter: 6 minutes"))
        #expect(!text.contains("Times can change"))
    }

    @Test("An on-demand ride reads like any ride, to the area the server names")
    func onDemandRide() {
        let area = Place(name: "Destination (part of Flex Zone 2)", lon: -84.6, lat: 33.9, vertexType: "TRANSIT",
                         stopId: "1:zone_2", isFlexArea: true)
        let ride = Self.leg("BUS", Self.stop("Transfer Point", id: "1:cujv"), area, at: 0, minutes: 20, route: "Zone 2")
        let text = Self.share(from: "Mall", to: "Home", [ride]).text

        #expect(text.contains("1. Bus Zone 2 at"))
        #expect(text.contains("   At Transfer Point"))
        #expect(text.contains("Get off at Destination (part of Flex Zone 2)"))
        #expect(!text.contains("zone_2") && !text.contains("cujv"))
    }

    @Test("A step without a headsign, route name or stop names still says what to do")
    func missingNames() {
        let coded = Place(name: " ", lon: -122, lat: 47, vertexType: "TRANSIT", stopId: "1_5", stopCode: "431")
        let nothing = Place(name: "", lon: -122, lat: 47, vertexType: "TRANSIT")
        let first = Self.leg("BUS", nothing, coded, at: 0, minutes: 10, headsign: "  ")
        let second = Self.leg("BUS", coded, nothing, at: 12, minutes: 10, route: "9")
        let walk = Self.leg("WALK", nothing, nothing, at: 22, minutes: 3)
        let last = Self.leg("WALK", nothing, Self.place("Destination"), at: 25, minutes: 3)
        let text = Self.share(from: "Home", to: "Work", [first, second, walk, last]).text
        let time = Formatters.formatDateToTime

        #expect(text.contains("1. Bus at \(time(first.startTime))\n   Get off at Stop #431 · \(time(first.endTime))"))
        #expect(text.contains("2. Bus 9 at \(time(second.startTime))\n   Arrive \(time(second.endTime))"))
        #expect(text.contains("3. Walk · \(Formatters.formatDistance(400)), about 3 minutes"))
        #expect(text.contains("4. Walk \(Formatters.formatDistance(400)) to Work"))
        // Nothing that names nothing: no "Toward", and no stop without a name.
        #expect(!text.contains("Toward") && !text.contains("Unknown") && !text.contains("   At "))
    }

    @Test("A trip past midnight names both days")
    func pastMidnight() throws {
        let night = Self.leg("BUS", Self.stop("A", id: "1_1"), Self.stop("B", id: "1_2"), at: 0, minutes: 50, route: "8",
                             day: Self.date(hour: 23, minute: 40))
        let share = Self.share(from: "Home", to: "Work", [night])
        let lines = share.text.components(separatedBy: "\n")

        #expect(lines[1] == Formatters.formatTripDates(from: night.startTime, to: night.endTime))

        // In a zone of its own: other suites move the process's default zone as this runs.
        let zone = try #require(TimeZone(identifier: "America/Los_Angeles"))
        let start = Self.date(hour: 23, minute: 40, in: zone)
        let enUS = Formatters(locale: Locale(identifier: "en_US"))
        let dates = enUS.formatTripDates(from: start, to: start.addingTimeInterval(50 * 60), in: zone)
        #expect(dates.contains("Thu, Dec 24") && dates.contains("Fri, Dec 25"))
        #expect(enUS.formatTripDates(from: start, to: start.addingTimeInterval(10 * 60), in: zone) == "Thu, Dec 24")
    }

    @Test("The day is in the zone the times are in")
    func dateZone() {
        let enUS = Formatters(locale: Locale(identifier: "en_US"))
        // Ten minutes either side of midnight, so any other zone would name another day.
        let late = Self.date(hour: 23, minute: 50)
        let early = late.addingTimeInterval(20 * 60)
        #expect(enUS.formatTripDates(from: late, to: late) == "Thu, Dec 24")
        #expect(enUS.formatTripDates(from: early, to: early) == "Fri, Dec 25")
        #expect(Formatters.formatDateToTime(late).contains("11:50") || Formatters.formatDateToTime(late).contains("23:50"))
    }

    @Test("A step's number is in the same digits as its durations", arguments: ["en_US", "ar_SA", "ar_MA"])
    func stepNumberDigits(_ identifier: String) {
        let formatter = Formatters(locale: Locale(identifier: identifier))
        #expect(formatter.formatTimeDuration(7 * 60).contains(formatter.formatStepNumber(7)))
    }

    @Test("A walk has one step, and no warning that times can change")
    func walkOnly() {
        let walk = Self.leg("WALK", Self.place("Home"), Self.place("Park"), at: 0, minutes: 12)
        let text = Self.share(from: "Home", to: "Park", [walk]).text

        #expect(text.hasSuffix("\n\n1. Walk \(Formatters.formatDistance(400)) to Park · About 12 minutes"))
    }

    @Test("The rider's own location is left out of the title")
    func currentLocation() {
        let walk = Self.leg("WALK", Self.place("Origin"), Self.place("Destination"), at: 0, minutes: 12)
        let here = Location.currentLocation(from: .init(latitude: 47.6, longitude: -122.3))
        let airport = TestHelpers.location(title: "Airport", lat: 47.4, lon: -122.3)

        let leaving = TripShareText(origin: here, destination: airport, itinerary: Self.itinerary([walk]))
        #expect(leaving.title == "Trip to Airport")
        #expect(!leaving.text.contains("Current Location"))

        let returning = TripShareText(origin: airport, destination: here, itinerary: Self.itinerary([walk]))
        #expect(returning.title == "Airport to Destination")
        #expect(!returning.text.contains("Current Location"))
    }

    @Test("A saved current location stays recognized even after its localized labels no longer match")
    func currentLocationSurvivesLanguageSwitch() throws {
        let walk = Self.leg("WALK", Self.place("Origin"), Self.place("Destination"), at: 0, minutes: 12)
        let original = Location.currentLocation(from: .init(latitude: 47.6, longitude: -122.3))
        let encoded = try JSONEncoder().encode(original)
        var json = try #require(try JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        // Simulate decoding in a different app language than the one used when encoding.
        json["title"] = "Ubicación actual"
        json["subTitle"] = "Ubicación GPS"
        let decoded = try JSONDecoder().decode(Location.self, from: JSONSerialization.data(withJSONObject: json))

        #expect(decoded.isCurrentLocation)

        let airport = TestHelpers.location(title: "Airport", lat: 47.4, lon: -122.3)
        let leaving = TripShareText(origin: decoded, destination: airport, itinerary: Self.itinerary([walk]))
        #expect(leaving.title == "Trip to Airport")
        #expect(!leaving.text.contains("Ubicación actual"))
    }

    @Test("Legacy current-location JSON without a marker falls back to localized labels")
    func legacyCurrentLocationFallback() throws {
        let current = Location.currentLocation(from: .init(latitude: 47.6, longitude: -122.3))
        let json: [String: Any] = [
            "id": UUID().uuidString,
            "title": current.title,
            "subTitle": current.subTitle,
            "latitude": 47.6,
            "longitude": -122.3,
            "date": 0.0
        ]
        let decoded = try JSONDecoder().decode(Location.self, from: JSONSerialization.data(withJSONObject: json))
        #expect(decoded.isCurrentLocation)
    }

    @Test("Every language keeps each name and time, and Arabic lines start right to left")
    func everyLanguage() throws {
        let keys = ["share.title_fmt", "share.title_to_fmt", "share.ride_fmt", "share.times_may_change", "share.trip"]
        for locale in LocalizationTests.StringTableTests.locales {
            let url = try #require(Localization.bundle.url(forResource: "Localizable", withExtension: "strings",
                                                           subdirectory: nil, localization: locale))
            let table = try #require(NSDictionary(contentsOf: url) as? [String: String])
            for key in keys {
                let format = try #require(table[key], "\(locale) has no \(key)")
                let line = String(format: format, "⟨one⟩", "⟨two⟩")
                #expect(line.contains("⟨one⟩") || !format.contains("%"), "\(locale) \(key) drops its first argument")
                #expect(line.contains("⟨two⟩") == format.contains("2$"), "\(locale) \(key): \(line)")
                if locale == "ar" {
                    let first = line.unicodeScalars.first { $0.properties.isAlphabetic }
                    #expect(first.map { (0x0600...0x06FF).contains($0.value) } == true, "ar \(key) starts left to right")
                }
            }
        }
    }

    // MARK: - Fixtures

    private static func share(from origin: String, to destination: String, _ legs: [Leg]) -> TripShareText {
        TripShareText(origin: TestHelpers.location(title: origin, lat: 47.61, lon: -122.33),
                      destination: TestHelpers.location(title: destination, lat: 47.62, lon: -122.34),
                      itinerary: itinerary(legs))
    }

    private static func itinerary(_ legs: [Leg]) -> Itinerary {
        Itinerary(duration: Int(legs.last!.endTime.timeIntervalSince(legs[0].startTime)),
                  startTime: legs[0].startTime, endTime: legs.last!.endTime,
                  walkTime: 0, transitTime: 0, waitingTime: 0, walkDistance: 0, walkLimitExceeded: false,
                  elevationLost: 0, elevationGained: 0, transfers: 0, legs: legs)
    }

    /// Thursday 24 December 2026, by default in the zone the formatters use. Not
    /// `Calendar.current`, whose zone disagreed with theirs in a full run, where other
    /// suites set the default zone.
    private static func date(hour: Int, minute: Int, in zone: TimeZone = .autoupdatingCurrent) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        return calendar.date(from: DateComponents(year: 2026, month: 12, day: 24, hour: hour, minute: minute))!
    }

    private static func place(_ name: String) -> Place {
        Place(name: name, lon: -122.3401, lat: 47.6094, vertexType: "NORMAL")
    }

    private static func stop(_ name: String, id: String) -> Place {
        Place(name: name, lon: -122.3401, lat: 47.6094, vertexType: "TRANSIT", stopId: id)
    }

    private static func dock(_ name: String) -> Place {
        Place(name: name, lon: -122.3401, lat: 47.6094, vertexType: "BIKESHARE", bikeShareId: "pronto:\(name)")
    }

    private static func leg(_ mode: String, _ from: Place, _ to: Place, at offset: Double, minutes: Double,
                            route: String? = nil, headsign: String? = nil, rented: Bool? = nil,
                            distance: Double = 400, day: Date = date(hour: 17, minute: 55)) -> Leg {
        let start = day.addingTimeInterval(offset * 60)
        let isTransit = LegMode(otpMode: mode)?.isTransit == true
        return Leg(startTime: start, endTime: start.addingTimeInterval(minutes * 60), mode: mode,
                   routeType: isTransit ? .bus : nil, routeColor: nil, routeTextColor: nil, route: route,
                   agencyName: nil, from: from, to: to, legGeometry: LegGeometry(points: "AA@@", length: 4),
                   distance: distance, transitLeg: isTransit, duration: Int(minutes * 60), realTime: nil,
                   streetNames: nil, pathway: nil, steps: nil, headsign: headsign, intermediateStops: nil,
                   rentedBike: rented)
    }
}
