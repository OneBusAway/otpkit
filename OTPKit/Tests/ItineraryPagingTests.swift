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

import Testing
import Foundation
import CoreLocation
import SwiftUI
import ViewInspector
@testable import OTPKit

// MARK: - Wire

@Suite("Page cursors on the wire")
struct PageCursorWireTests {
    private let request = TripPlanRequest(
        origin: CLLocationCoordinate2D(latitude: 47.6097, longitude: -122.3331),
        destination: CLLocationCoordinate2D(latitude: 47.6154, longitude: -122.3208),
        date: Date(timeIntervalSince1970: 1_766_300_000),
        time: Date(timeIntervalSince1970: 1_766_300_000),
        arriveBy: true
    )

    /// `file` with `previousPageCursor` and `nextPageCursor` set in the object at `path`.
    private func fixture(_ file: String, cursorsAt path: [String]) throws -> Data {
        var json = try #require(try JSONSerialization.jsonObject(with: Fixtures.loadData(file: file)) as? [String: Any])
        func setCursors(in object: [String: Any], path: ArraySlice<String>) -> [String: Any] {
            var object = object
            if let key = path.first, let child = object[key] as? [String: Any] {
                object[key] = setCursors(in: child, path: path.dropFirst())
            } else {
                object["previousPageCursor"] = "before"
                object["nextPageCursor"] = "after"
            }
            return object
        }
        json = setCursors(in: json, path: path[...])
        return try JSONSerialization.data(withJSONObject: json)
    }

    private func graphQLPayload(_ loader: MockDataLoader) throws -> (query: String, variables: [String: Any]) {
        let body = try #require(loader.lastRequest?.httpBody)
        let payload = try #require(try JSONSerialization.jsonObject(with: body) as? [String: Any])
        return (try #require(payload["query"] as? String), try #require(payload["variables"] as? [String: Any]))
    }

    private func restItems(_ loader: MockDataLoader) throws -> [URLQueryItem] {
        let url = try #require(loader.lastRequest?.url)
        return try #require(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
    }

    @Test("page(_:) changes the cursor and nothing else")
    func pageKeepsTheRequest() {
        let page = request.page("abc")
        #expect(page.pageCursor == "abc")
        #expect(request.pageCursor == nil)
        #expect(page != request)
        #expect(page == request.page("abc"))
        #expect(page.page("def") != page)

        let unpaged = TripPlanRequest(
            origin: page.origin, destination: page.destination, date: page.date, time: page.time,
            transportModes: page.transportModes, maxWalkDistance: page.maxWalkDistance,
            wheelchairAccessible: page.wheelchairAccessible, arriveBy: page.arriveBy, viaPoint: page.viaPoint
        )
        #expect(unpaged == request)
    }

    @Test("A GraphQL first page sends no cursor and asks for both")
    func graphQLFirstPage() async throws {
        let loader = MockDataLoader()
        loader.mockResponse(data: try fixture("graphql_plan_success.json", cursorsAt: ["data", "plan"]))
        let service = GraphQLAPIService(baseURL: URL(string: "https://otp.example.com/otp/")!, dataLoader: loader)

        let response = try await service.fetchPlan(request)

        let (query, variables) = try graphQLPayload(loader)
        #expect(!query.contains("$pageCursor"))
        #expect(!query.contains("pageCursor:"))
        #expect(variables["pageCursor"] == nil)
        #expect(query.contains("previousPageCursor"))
        #expect(query.contains("nextPageCursor"))
        #expect(response.previousPageCursor == "before")
        #expect(response.nextPageCursor == "after")
        #expect(response.plan?.itineraries.count == 3)
    }

    @Test("A GraphQL page sends its cursor as a variable")
    func graphQLPage() async throws {
        let loader = MockDataLoader()
        loader.mockResponse(data: Fixtures.loadData(file: "graphql_plan_success.json"))
        let service = GraphQLAPIService(baseURL: URL(string: "https://otp.example.com/otp/")!, dataLoader: loader)

        let response = try await service.fetchPlan(request.page("abc=="))

        let (query, variables) = try graphQLPayload(loader)
        #expect(query.contains("$pageCursor: String"))
        #expect(query.contains("pageCursor: $pageCursor"))
        #expect(variables["pageCursor"] as? String == "abc==")
        #expect(variables["arriveBy"] as? Bool == true)
        // A plan without cursors (no transit, or the last page) ends paging.
        #expect(response.previousPageCursor == nil)
        #expect(response.nextPageCursor == nil)
    }

    @Test("A REST first page sends no cursor and reads both")
    func restFirstPage() async throws {
        let loader = MockDataLoader()
        loader.mockResponse(data: try fixture("otp_response_success.json", cursorsAt: []))
        let service = RestAPIService(baseURL: URL(string: "https://otp.example.com")!, dataLoader: loader)

        let response = try await service.fetchPlan(request)

        #expect(try restItems(loader).contains { $0.name == "pageCursor" } == false)
        #expect(response.previousPageCursor == "before")
        #expect(response.nextPageCursor == "after")
    }

    @Test("A REST page sends its cursor, and an OTP 1 plan has none")
    func restPage() async throws {
        let loader = MockDataLoader()
        loader.mockResponse(data: Fixtures.loadData(file: "otp_response_success.json"))
        let service = RestAPIService(baseURL: URL(string: "https://otp.example.com")!, dataLoader: loader)

        let response = try await service.fetchPlan(request.page("a+b/c="))

        let items = try restItems(loader)
        #expect(items.filter { $0.name == "pageCursor" }.map(\.value) == ["a+b/c="])
        #expect(items.contains { $0.name == "maxWalkDistance" })
        #expect(response.previousPageCursor == nil)
        #expect(response.nextPageCursor == nil)
    }
}

// MARK: - Merging

/// Trips for the merge and view model tests: one bus ride, with a walk to it.
enum PagingFixtures {
    static let base = Date(timeIntervalSince1970: 1_766_336_400)

    static func place(_ name: String, stop: String?) -> Place {
        Place(name: name, lon: -122.3, lat: 47.6, vertexType: stop == nil ? "NORMAL" : "TRANSIT", stopId: stop)
    }

    /// A trip on `route` leaving `minutes` after `base` on schedule, `delay` seconds late.
    /// `walkShift` moves the walk to the stop, which live data retimes between fetches.
    static func trip(
        _ minutes: Int,
        route: String = "2",
        delay: Int = 0,
        walkShift: TimeInterval = 0
    ) -> Itinerary {
        let scheduled = base.addingTimeInterval(TimeInterval(minutes * 60))
        let rideStart = scheduled.addingTimeInterval(TimeInterval(delay))
        let walk = Leg(
            startTime: rideStart.addingTimeInterval(-300 + walkShift), endTime: rideStart.addingTimeInterval(walkShift),
            mode: "WALK", routeType: .nonTransit, routeColor: nil, routeTextColor: nil, route: nil, agencyName: nil,
            from: place("Origin", stop: nil), to: place("3rd & Pike", stop: "kcm:100"),
            legGeometry: LegGeometry(points: "", length: 0), distance: 300, transitLeg: false, duration: 300,
            realTime: nil, streetNames: nil, pathway: nil, steps: nil, headsign: nil, intermediateStops: nil
        )
        let ride = Leg(
            startTime: rideStart, endTime: rideStart.addingTimeInterval(900),
            mode: "BUS", routeType: .bus, routeColor: nil, routeTextColor: nil, route: route, agencyName: "Metro",
            from: place("3rd & Pike", stop: "kcm:100"), to: place("Madison & 9th", stop: "kcm:200"),
            legGeometry: LegGeometry(points: "", length: 0), distance: 2000, transitLeg: true, duration: 900,
            realTime: delay != 0, streetNames: nil, pathway: nil, steps: nil, headsign: "Downtown", intermediateStops: nil,
            departureDelay: delay
        )
        return Itinerary(
            duration: 1200, startTime: walk.startTime, endTime: ride.endTime, walkTime: 300, transitTime: 900,
            waitingTime: 0, walkDistance: 300, walkLimitExceeded: false, elevationLost: 0, elevationGained: 0,
            transfers: 0, legs: [walk, ride]
        )
    }

    static func response(_ trips: [Itinerary], earlier: String? = nil, later: String? = nil) -> OTPResponse {
        let plain = TestHelpers.response(with: trips)
        return OTPResponse(
            requestParameters: plain.requestParameters, plan: plain.plan, error: nil,
            previousPageCursor: earlier, nextPageCursor: later
        )
    }
}

@Suite("Merging a page of trips")
struct ItineraryMergeTests {
    private let shown = [PagingFixtures.trip(10), PagingFixtures.trip(15), PagingFixtures.trip(20)]

    @Test("Depart at: earlier trips go above and later trips below, rows on screen unmoved")
    func departAt() {
        let earlier = ItineraryPaging.merged(
            shown, page: [PagingFixtures.trip(0), PagingFixtures.trip(5)], direction: .earlier, arriveBy: false
        )
        #expect(earlier.itineraries == [PagingFixtures.trip(0), PagingFixtures.trip(5)] + shown)
        #expect(earlier.added == 2)

        let later = ItineraryPaging.merged(shown, page: [PagingFixtures.trip(25)], direction: .later, arriveBy: false)
        #expect(later.itineraries == shown + [PagingFixtures.trip(25)])
        #expect(later.added == 1)
    }

    @Test("Arrive by: later trips go above and earlier trips below, in the server's order")
    func arriveBy() {
        // OTP orders an arrive-by page latest departure first.
        let shown = Array(self.shown.reversed())
        let later = ItineraryPaging.merged(
            shown, page: [PagingFixtures.trip(30), PagingFixtures.trip(25)], direction: .later, arriveBy: true
        )
        #expect(later.itineraries == [PagingFixtures.trip(30), PagingFixtures.trip(25)] + shown)

        let earlier = ItineraryPaging.merged(
            shown, page: [PagingFixtures.trip(5), PagingFixtures.trip(0)], direction: .earlier, arriveBy: true
        )
        #expect(earlier.itineraries == shown + [PagingFixtures.trip(5), PagingFixtures.trip(0)])
        #expect(ItineraryPaging.topDirection(arriveBy: true) == .later)
        #expect(ItineraryPaging.topDirection(arriveBy: false) == .earlier)
    }

    @Test("A trip already shown is left out and the shown one kept, even retimed by live data")
    func dropsTripsAlreadyShown() {
        // Adelaide's previous arrive-by page repeats four trips of the first page.
        let retimed = PagingFixtures.trip(15, delay: 120, walkShift: 60)
        let merge = ItineraryPaging.merged(
            shown, page: [PagingFixtures.trip(5), retimed, PagingFixtures.trip(20)], direction: .earlier, arriveBy: false
        )
        #expect(merge.itineraries == [PagingFixtures.trip(5)] + shown)
        #expect(merge.added == 1)
        #expect(!merge.itineraries.contains(retimed))

        let none = ItineraryPaging.merged(shown, page: shown, direction: .later, arriveBy: false)
        #expect(none.itineraries == shown)
        #expect(none.added == 0)
    }

    @Test("Trips differ by route, by scheduled departure and by stop")
    func signatures() {
        let trip = ItinerarySignature(PagingFixtures.trip(10))
        #expect(ItinerarySignature(PagingFixtures.trip(10, delay: 180, walkShift: 90)) == trip)
        #expect(ItinerarySignature(PagingFixtures.trip(10, route: "3")) != trip)
        #expect(ItinerarySignature(PagingFixtures.trip(11)) != trip)
        // Two minutes late at 10 is not the trip scheduled at 12.
        #expect(ItinerarySignature(PagingFixtures.trip(10, delay: 120)) != ItinerarySignature(PagingFixtures.trip(12)))

        // A page repeating a trip twice adds it once.
        let merge = ItineraryPaging.merged([], page: [PagingFixtures.trip(5), PagingFixtures.trip(5)], direction: .later, arriveBy: false)
        #expect(merge.added == 1)
    }

    @Test("Walking trips with identical endpoint names but different coordinates stay distinct")
    func sameNameWalksWithDifferentCoordinatesStayDistinct() {
        func walkTrip(fromLat: Double, fromLon: Double, toLat: Double, toLon: Double, shift: TimeInterval = 0) -> Itinerary {
            let start = PagingFixtures.base.addingTimeInterval(shift)
            let end = start.addingTimeInterval(600)
            let walk = Leg(
                startTime: start, endTime: end,
                mode: "WALK", routeType: .nonTransit, routeColor: nil, routeTextColor: nil, route: nil, agencyName: nil,
                from: Place(name: "Park", lon: fromLon, lat: fromLat, vertexType: "NORMAL", stopId: nil),
                to: Place(name: "Station", lon: toLon, lat: toLat, vertexType: "NORMAL", stopId: nil),
                legGeometry: LegGeometry(points: "", length: 0), distance: 500, transitLeg: false, duration: 600,
                realTime: nil, streetNames: nil, pathway: nil, steps: nil, headsign: nil, intermediateStops: nil
            )
            return Itinerary(
                duration: 600, startTime: start, endTime: end, walkTime: 600, transitTime: 0,
                waitingTime: 0, walkDistance: 500, walkLimitExceeded: false, elevationLost: 0, elevationGained: 0,
                transfers: 0, legs: [walk]
            )
        }

        let first = walkTrip(fromLat: 47.6000, fromLon: -122.3000, toLat: 47.6100, toLon: -122.3100)
        let second = walkTrip(fromLat: 47.6500, fromLon: -122.3500, toLat: 47.6600, toLon: -122.3600)
        let retimedFirst = walkTrip(fromLat: 47.6000, fromLon: -122.3000, toLat: 47.6100, toLon: -122.3100, shift: 90)

        #expect(ItinerarySignature(first) != ItinerarySignature(second))
        #expect(ItinerarySignature(first) == ItinerarySignature(retimedFirst))

        let merge = ItineraryPaging.merged([first], page: [second, retimedFirst], direction: .later, arriveBy: false)
        #expect(merge.added == 1)
        #expect(merge.itineraries == [first, second])
    }

    @Test("Express and local rides stay distinct while delay-only updates still collapse")
    func expressAndLocalStayDistinct() {
        let scheduled = PagingFixtures.base.addingTimeInterval(600)
        func transitTrip(
            endOffset: TimeInterval,
            stops: [Place],
            departureDelay: Int = 0,
            arrivalDelay: Int? = nil
        ) -> Itinerary {
            let start = scheduled.addingTimeInterval(TimeInterval(departureDelay))
            let end = scheduled.addingTimeInterval(endOffset + TimeInterval(arrivalDelay ?? departureDelay))
            let ride = Leg(
                startTime: start, endTime: end,
                mode: "BUS", routeType: .bus, routeColor: nil, routeTextColor: nil, route: "40", agencyName: "Metro",
                from: PagingFixtures.place("3rd & Pike", stop: "kcm:100"),
                to: PagingFixtures.place("Madison & 9th", stop: "kcm:200"),
                legGeometry: LegGeometry(points: "", length: 0), distance: 2000, transitLeg: true,
                duration: Int(end.timeIntervalSince(start)), realTime: departureDelay != 0,
                streetNames: nil, pathway: nil, steps: nil, headsign: "Downtown",
                intermediateStops: stops, departureDelay: departureDelay, arrivalDelay: arrivalDelay
            )
            return Itinerary(
                duration: ride.duration, startTime: start, endTime: end, walkTime: 0, transitTime: ride.duration,
                waitingTime: 0, walkDistance: 0, walkLimitExceeded: false, elevationLost: 0, elevationGained: 0,
                transfers: 0, legs: [ride]
            )
        }

        let express = transitTrip(endOffset: 900, stops: [PagingFixtures.place("Stop B", stop: "kcm:150")])
        let local = transitTrip(
            endOffset: 1500,
            stops: [PagingFixtures.place("Stop A", stop: "kcm:120"), PagingFixtures.place("Stop C", stop: "kcm:180")]
        )
        let delayedExpress = transitTrip(
            endOffset: 900,
            stops: [PagingFixtures.place("Stop B", stop: "kcm:150")],
            departureDelay: 120,
            arrivalDelay: 180
        )

        #expect(ItinerarySignature(express) != ItinerarySignature(local))
        #expect(ItinerarySignature(express) == ItinerarySignature(delayedExpress))

        let merge = ItineraryPaging.merged([express], page: [local, delayedExpress], direction: .later, arriveBy: false)
        #expect(merge.added == 1)
        #expect(merge.itineraries == [express, local])
    }
}

// MARK: - View model

/// Answers the first page from `plan` and each page from `pages`, keyed by cursor.
/// `@unchecked Sendable`: `fetchPlan` runs off the main actor, and a page and a new plan
/// can be in flight at once, so every read and write goes through `lock`.
private final class PagingAPIService: APIService, @unchecked Sendable {
    private let lock = NSLock()
    private var storedPlan: OTPResponse
    private var storedPages: [String: Result<OTPResponse, Error>] = [:]
    private var storedRequests: [TripPlanRequest] = []

    var plan: OTPResponse {
        get { lock.withLock { storedPlan } }
        set { lock.withLock { storedPlan = newValue } }
    }

    var pages: [String: Result<OTPResponse, Error>] {
        get { lock.withLock { storedPages } }
        set { lock.withLock { storedPages = newValue } }
    }

    var requests: [TripPlanRequest] {
        lock.withLock { storedRequests }
    }

    init(plan: OTPResponse) {
        storedPlan = plan
    }

    func fetchPlan(_ request: TripPlanRequest) async throws -> OTPResponse {
        let (plan, pages) = lock.withLock {
            storedRequests.append(request)
            return (storedPlan, storedPages)
        }
        guard let cursor = request.pageCursor else { return plan }
        guard let page = pages[cursor] else { throw URLError(.badServerResponse) }
        return try page.get()
    }
}

@Suite("Earlier and later trips in the planner", .serialized)
@MainActor
struct ItineraryPagingViewModelTests {
    private let shown = [PagingFixtures.trip(10), PagingFixtures.trip(15), PagingFixtures.trip(20)]

    private func makeViewModel(
        _ api: PagingAPIService,
        center: NotificationCenter = NotificationCenter(),
        arriveBy: Bool = false
    ) async -> TripPlannerViewModel {
        let defaults = UserDefaults.standard
        defaults.removeObject(forKey: "OTPKit.TripOptions.wheelchairAccessible")
        defaults.removeObject(forKey: "OTPKit.TripOptions.maxWalkingDistance")
        defaults.removeObject(forKey: "OTPKit.TripOptions.routePreference")

        let viewModel = TripPlannerViewModel(
            config: TestFixtures.makeOTPConfiguration(),
            apiService: api,
            mapCoordinator: MapCoordinator(mapProvider: MockMapProvider()),
            notificationCenter: center,
            currentLocationProvider: { nil }
        )
        viewModel.selectedOrigin = TestHelpers.location(title: "Origin", lat: 47.61, lon: -122.33)
        viewModel.selectedDestination = TestHelpers.location(title: "Destination", lat: 47.62, lon: -122.32)
        if arriveBy {
            viewModel.timePreference = .arriveBy
            viewModel.departureDate = PagingFixtures.base
            viewModel.departureTime = PagingFixtures.base
        }
        viewModel.planTrip()
        await viewModel.activePlanTask?.value
        return viewModel
    }

    private func load(_ direction: ResultsPageDirection, on viewModel: TripPlannerViewModel) async {
        viewModel.loadPage(direction)
        await viewModel.activePageTask?.value
    }

    @Test("An OTP 1 plan, with no cursors, offers no pages")
    func noCursorsNoButtons() async {
        let api = PagingAPIService(plan: PagingFixtures.response(shown))
        let viewModel = await makeViewModel(api)

        #expect(!viewModel.offersPage(.earlier))
        #expect(!viewModel.offersPage(.later))
        viewModel.loadPage(.later)
        #expect(viewModel.activePageTask == nil)
        #expect(api.requests.count == 1)
    }

    @Test("Later trips go below, asked for as the first request plus the cursor")
    func loadsLaterTrips() async throws {
        let api = PagingAPIService(plan: PagingFixtures.response(shown, earlier: "e1", later: "l1"))
        api.pages["l1"] = .success(PagingFixtures.response([PagingFixtures.trip(25)], earlier: "e2", later: "l2"))
        let viewModel = await makeViewModel(api)
        #expect(viewModel.offersPage(.earlier))
        #expect(viewModel.offersPage(.later))

        await load(.later, on: viewModel)

        #expect(viewModel.itineraries == shown + [PagingFixtures.trip(25)])
        let first = try #require(api.requests.first)
        #expect(api.requests.last == first.page("l1"))
        // Only the later cursor moves; earlier still steps back from the first page.
        #expect(viewModel.paging?.cursor(for: .later) == "l2")
        #expect(viewModel.paging?.cursor(for: .earlier) == "e1")
        #expect(viewModel.tripPlanResponse?.nextPageCursor == "l2")
        #expect(viewModel.paging?.loading == nil)
        #expect(viewModel.pageNote(.later) == nil)
    }

    @Test("Arrive by: later trips go above the list")
    func arriveByLaterGoesAbove() async {
        let shown = Array(self.shown.reversed())
        let api = PagingAPIService(plan: PagingFixtures.response(shown, earlier: "e1", later: "l1"))
        api.pages["l1"] = .success(PagingFixtures.response([PagingFixtures.trip(30), PagingFixtures.trip(25)], later: "l2"))
        let viewModel = await makeViewModel(api, arriveBy: true)

        await load(.later, on: viewModel)

        #expect(viewModel.itineraries == [PagingFixtures.trip(30), PagingFixtures.trip(25)] + shown)
        #expect(api.requests.last?.arriveBy == true)
    }

    @Test("A page posts neither itinerariesUpdated nor tripPlanEmpty")
    func pagePostsNoPlanNotifications() async {
        let api = PagingAPIService(plan: PagingFixtures.response(shown, earlier: "e1", later: "l1"))
        api.pages["l1"] = .success(PagingFixtures.response([PagingFixtures.trip(25)]))
        api.pages["e1"] = .success(PagingFixtures.response([]))
        let center = NotificationCenter()
        var posted: [Notification.Name] = []
        let tokens = [Notifications.itinerariesUpdated, Notifications.tripPlanEmpty].map { name in
            center.addObserver(forName: name, object: nil, queue: nil) { posted.append($0.name) }
        }
        defer { tokens.forEach(center.removeObserver) }

        let viewModel = await makeViewModel(api, center: center)
        #expect(posted == [Notifications.itinerariesUpdated])

        await load(.later, on: viewModel)
        await load(.earlier, on: viewModel)

        #expect(viewModel.itineraries.count == 4)
        #expect(posted == [Notifications.itinerariesUpdated])
    }

    @Test("A page leaves the picked trip alone")
    func keepsSelectedItinerary() async {
        let api = PagingAPIService(plan: PagingFixtures.response(shown, later: "l1"))
        api.pages["l1"] = .success(PagingFixtures.response([PagingFixtures.trip(25)]))
        let viewModel = await makeViewModel(api)
        viewModel.selectedItinerary = shown[1]

        await load(.later, on: viewModel)

        #expect(viewModel.selectedItinerary == shown[1])
        #expect(viewModel.itineraries.count == 4)
    }

    @Test("A page leaves the preview open")
    func keepsPreview() async {
        let api = PagingAPIService(plan: PagingFixtures.response(shown, earlier: "e1"))
        api.pages["e1"] = .success(PagingFixtures.response([PagingFixtures.trip(5)]))
        let viewModel = await makeViewModel(api)
        viewModel.handleItineraryPreview(shown[0])
        let preview = viewModel.activeSheet

        await load(.earlier, on: viewModel)

        #expect(viewModel.activeSheet == preview)
        if case .preview(let trip) = viewModel.activeSheet {
            #expect(trip.itinerary == shown[0])
        } else {
            Issue.record("The preview closed: \(String(describing: viewModel.activeSheet))")
        }
        #expect(viewModel.itineraries.first == PagingFixtures.trip(5))
    }

    @Test("A page leaves a started trip alone")
    func keepsStartedTrip() async {
        let api = PagingAPIService(plan: PagingFixtures.response(shown, later: "l1"))
        api.pages["l1"] = .success(PagingFixtures.response([PagingFixtures.trip(25)]))
        let viewModel = await makeViewModel(api)
        viewModel.handleTripStarted(shown[2])
        let directions = viewModel.activeSheet

        await load(.later, on: viewModel)

        #expect(viewModel.activeSheet == directions)
        if case .directions(let trip) = viewModel.activeSheet {
            #expect(trip.itinerary == shown[2])
        } else {
            Issue.record("The started trip closed: \(String(describing: viewModel.activeSheet))")
        }
        #expect(viewModel.selectedItinerary == shown[2])
    }

    @Test("A failed page keeps the trips and the cursor, so trying again asks for the same page")
    func failedPage() async {
        let api = PagingAPIService(plan: PagingFixtures.response(shown, later: "l1"))
        let viewModel = await makeViewModel(api)

        await load(.later, on: viewModel)

        #expect(viewModel.itineraries == shown)
        #expect(viewModel.pageNote(.later) == .failed)
        #expect(viewModel.offersPage(.later))

        api.pages["l1"] = .success(PagingFixtures.response([PagingFixtures.trip(25)]))
        viewModel.loadPage(.later)
        #expect(viewModel.pageNote(.later) == nil)
        #expect(viewModel.paging?.loading == .later)
        await viewModel.activePageTask?.value

        #expect(api.requests.suffix(2).map(\.pageCursor) == ["l1", "l1"])
        #expect(viewModel.itineraries.count == 4)
    }

    @Test("A page with nothing new says so and steps on with its own cursor")
    func duplicatePage() async {
        let api = PagingAPIService(plan: PagingFixtures.response(shown, earlier: "e1"))
        api.pages["e1"] = .success(PagingFixtures.response([PagingFixtures.trip(10, delay: 60)], earlier: "e2"))
        api.pages["e2"] = .success(PagingFixtures.response([]))
        let viewModel = await makeViewModel(api)
        let before = viewModel.tripPlanResponse

        await load(.earlier, on: viewModel)

        #expect(viewModel.tripPlanResponse == before)
        #expect(viewModel.pageNote(.earlier) == .noneFound)
        #expect(viewModel.paging?.cursor(for: .earlier) == "e2")

        // The last page has no cursor: the button goes, the note stays.
        await load(.earlier, on: viewModel)
        #expect(!viewModel.offersPage(.earlier))
        #expect(viewModel.pageNote(.earlier) == .noneFound)
    }

    @Test("A transient error page keeps the cursor and shows the retryable failed state")
    func errorPage() async {
        let api = PagingAPIService(plan: PagingFixtures.response(shown, later: "l1"))
        let error = TestHelpers.response(
            with: [],
            error: ErrorResponse(id: nil, message: "Service unavailable", messageCode: .systemError)
        )
        api.pages["l1"] = .success(error)
        let viewModel = await makeViewModel(api)

        await load(.later, on: viewModel)

        #expect(viewModel.itineraries == shown)
        #expect(viewModel.pageNote(.later) == .failed)
        #expect(viewModel.offersPage(.later))

        api.pages["l1"] = .success(PagingFixtures.response([PagingFixtures.trip(25)]))
        await load(.later, on: viewModel)

        #expect(api.requests.suffix(2).map(\.pageCursor) == ["l1", "l1"])
        #expect(viewModel.itineraries == shown + [PagingFixtures.trip(25)])
        #expect(viewModel.pageNote(.later) == nil)
    }

    @Test("A deterministic no-results page keeps stepping with its cursor")
    func noTransitTimesPageAdvancesCursor() async {
        let api = PagingAPIService(plan: PagingFixtures.response(shown, later: "l1"))
        let base = TestHelpers.response(with: [])
        let noResults = OTPResponse(
            requestParameters: base.requestParameters,
            plan: base.plan,
            error: ErrorResponse(id: nil, message: "No trips in window", messageCode: .noTransitTimes),
            previousPageCursor: nil,
            nextPageCursor: "l2"
        )
        api.pages["l1"] = .success(noResults)
        api.pages["l2"] = .success(PagingFixtures.response([PagingFixtures.trip(25)]))
        let viewModel = await makeViewModel(api)

        await load(.later, on: viewModel)

        #expect(viewModel.itineraries == shown)
        #expect(viewModel.pageNote(.later) == .noneFound)
        #expect(viewModel.paging?.cursor(for: .later) == "l2")
        #expect(viewModel.offersPage(.later))

        await load(.later, on: viewModel)

        #expect(api.requests.suffix(2).map(\.pageCursor) == ["l1", "l2"])
        #expect(viewModel.itineraries == shown + [PagingFixtures.trip(25)])
        #expect(viewModel.pageNote(.later) == nil)
    }

    @Test("An unknown routing error keeps stepping with its cursor")
    func unknownPageErrorAdvancesCursor() async {
        let api = PagingAPIService(plan: PagingFixtures.response(shown, later: "l1"))
        let base = TestHelpers.response(with: [])
        let unknown = OTPResponse(
            requestParameters: base.requestParameters,
            plan: base.plan,
            error: ErrorResponse(id: nil, message: "Unrecognized routing code", messageCode: .unknown),
            previousPageCursor: nil,
            nextPageCursor: "l2"
        )
        api.pages["l1"] = .success(unknown)
        api.pages["l2"] = .success(PagingFixtures.response([PagingFixtures.trip(25)]))
        let viewModel = await makeViewModel(api)

        await load(.later, on: viewModel)

        #expect(viewModel.itineraries == shown)
        #expect(viewModel.pageNote(.later) == .noneFound)
        #expect(viewModel.paging?.cursor(for: .later) == "l2")
        #expect(viewModel.offersPage(.later))

        await load(.later, on: viewModel)

        #expect(api.requests.suffix(2).map(\.pageCursor) == ["l1", "l2"])
        #expect(viewModel.itineraries == shown + [PagingFixtures.trip(25)])
        #expect(viewModel.pageNote(.later) == nil)
    }

    @Test("Changing the time stops paging, even with the results still on screen")
    func inputChangeStopsPaging() async {
        let api = PagingAPIService(plan: PagingFixtures.response(shown, earlier: "e1", later: "l1"))
        let viewModel = await makeViewModel(api, arriveBy: true)
        #expect(viewModel.offersPage(.later))

        // The time picker sets the time without clearing the results.
        viewModel.updateDepartureTime(PagingFixtures.base.addingTimeInterval(3600))

        #expect(!viewModel.itineraries.isEmpty)
        #expect(!viewModel.offersPage(.later))
        #expect(!viewModel.offersPage(.earlier))
        viewModel.loadPage(.later)
        #expect(api.requests.count == 1)
    }

    @Test("Only one page loads at a time")
    func oneAtATime() async {
        let api = PagingAPIService(plan: PagingFixtures.response(shown, earlier: "e1", later: "l1"))
        api.pages["l1"] = .success(PagingFixtures.response([PagingFixtures.trip(25)]))
        let viewModel = await makeViewModel(api)

        viewModel.loadPage(.later)
        let task = viewModel.activePageTask
        viewModel.loadPage(.earlier)
        #expect(viewModel.activePageTask == task)
        #expect(viewModel.paging?.loading == .later)
        await task?.value

        #expect(api.requests.compactMap(\.pageCursor) == ["l1"])
    }

    @Test("A new plan drops a page still loading")
    func newPlanDropsPage() async {
        let api = PagingAPIService(plan: PagingFixtures.response(shown, later: "l1"))
        api.pages["l1"] = .success(PagingFixtures.response([PagingFixtures.trip(25)], later: "l2"))
        let viewModel = await makeViewModel(api)

        viewModel.loadPage(.later)
        let page = viewModel.activePageTask
        api.plan = PagingFixtures.response([PagingFixtures.trip(40)], later: "n1")
        viewModel.planTrip()
        #expect(viewModel.paging == nil)
        await page?.value
        await viewModel.activePlanTask?.value

        #expect(viewModel.itineraries == [PagingFixtures.trip(40)])
        #expect(viewModel.paging?.cursor(for: .later) == "n1")
        #expect(viewModel.paging?.loading == nil)
    }

    @Test("Changing mode or resetting clears the pages")
    func invalidationClearsPages() async {
        let api = PagingAPIService(plan: PagingFixtures.response(shown, later: "l1"))
        let viewModel = await makeViewModel(api)
        #expect(viewModel.paging != nil)

        viewModel.selectTransportMode(.walk)
        #expect(viewModel.paging == nil)
        #expect(!viewModel.offersPage(.later))

        let again = await makeViewModel(api)
        again.resetTripPlanner()
        #expect(again.paging == nil)
    }

    @Test("VoiceOver hears how many trips a page added")
    func announcements() {
        #expect(ResultsPageText.announcement(added: 0, direction: .later) == ResultsPageText.note(.noneFound, direction: .later))
        let one = ResultsPageText.announcement(added: 1, direction: .earlier)
        let three = ResultsPageText.announcement(added: 3, direction: .earlier)
        #expect(one.contains("1"))
        #expect(three.contains("3"))
        #expect(one != three)
        #expect(ResultsPageText.announcement(added: 3, direction: .later) != three)
    }
}

// MARK: - Placement

@Suite("Earlier and later trip buttons")
@MainActor
struct ResultsPageButtonTests {
    private func directions(arriveBy: Bool) async throws -> [ResultsPageDirection] {
        let shown = [PagingFixtures.trip(10), PagingFixtures.trip(15)]
        let api = PagingAPIService(plan: PagingFixtures.response(shown, earlier: "e1", later: "l1"))
        let viewModel = TripPlannerViewModel(
            config: TestFixtures.makeOTPConfiguration(),
            apiService: api,
            mapCoordinator: MapCoordinator(mapProvider: MockMapProvider()),
            notificationCenter: NotificationCenter(),
            currentLocationProvider: { nil }
        )
        viewModel.selectedOrigin = TestHelpers.location(title: "Origin", lat: 47.61, lon: -122.33)
        viewModel.selectedDestination = TestHelpers.location(title: "Destination", lat: 47.62, lon: -122.32)
        if arriveBy {
            viewModel.timePreference = .arriveBy
            viewModel.departureDate = PagingFixtures.base
            viewModel.departureTime = PagingFixtures.base
        }
        viewModel.planTrip()
        await viewModel.activePlanTask?.value

        // Three rows: a button, the list, a button.
        let stack = try PagedTripResults(viewModel: viewModel).inspect().vStack()
        #expect(throws: Never.self) { try stack.view(TripPlannerResultsView.self, 1) }
        return try stack.findAll(ResultsPageButton.self).map { try $0.actualView().direction }
    }

    @Test("Depart at: earlier above the list, later below")
    func departAtOrder() async throws {
        #expect(try await directions(arriveBy: false) == [.earlier, .later])
    }

    @Test("Arrive by: later above the list, earlier below")
    func arriveByOrder() async throws {
        #expect(try await directions(arriveBy: true) == [.later, .earlier])
    }

    // The hint is checked in the demo app: ViewInspector can't read this one on iOS 26.
    @Test("A note alone shows no button; a loading button says so and is off")
    func noteAndLoading() throws {
        let noteOnly = ResultsPageButton(direction: .earlier, showsButton: false, isLoading: false, isEnabled: true, note: .noneFound) {}
        #expect(throws: (any Error).self) { try noteOnly.inspect().find(ViewType.Button.self) }
        #expect(try noteOnly.inspect().find(text: ResultsPageText.note(.noneFound, direction: .earlier)) != nil)

        let loading = ResultsPageButton(direction: .later, showsButton: true, isLoading: true, isEnabled: false, note: nil) {}
        let button = try loading.inspect().find(ViewType.Button.self)
        #expect(try button.isDisabled())
        #expect(throws: Never.self) { try button.find(text: ResultsPageText.loading(.later)) }
        #expect(throws: Never.self) { try button.find(ViewType.ProgressView.self) }
    }

    @Test("Tapping a button runs its action")
    func tap() throws {
        var tapped = 0
        let button = ResultsPageButton(direction: .later, showsButton: true, isLoading: false, isEnabled: true, note: nil) { tapped += 1 }
        try button.inspect().find(ViewType.Button.self).tap()
        #expect(tapped == 1)
    }
}
