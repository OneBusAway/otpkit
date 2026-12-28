//
//  TripProgressTests.swift
//  OTPKit
//
//  Created by Claude on 7/28/26.
//

import Testing
import Foundation
import SwiftUI
import ViewInspector
@testable import OTPKit

/// Tests for the in-trip panel's clock-driven progress engine.
struct TripProgressTests {

    /// A fixed reference so phase math never depends on the wall clock.
    let tripStart = Date(timeIntervalSince1970: 1_753_000_000)

    // MARK: - Fixtures

    /// Walk 3m → wait 4m → ride 30m (5 intermediate stops) → walk 2m.
    func makeItinerary() -> Itinerary {
        let walkEnd = tripStart.addingTimeInterval(180)
        let busStart = tripStart.addingTimeInterval(420)
        let busEnd = busStart.addingTimeInterval(1800)
        let finalWalkEnd = busEnd.addingTimeInterval(120)

        let boardStop = Place(name: "Fauntleroy Way SW & SW Myrtle St", lon: -122.3, lat: 47.5,
                              vertexType: "STOP", stopId: "1_13860", stopCode: "13860")
        let alightStop = Place(name: "3rd Ave & Virginia St", lon: -122.33, lat: 47.61,
                               vertexType: "STOP", stopId: "1_431", stopCode: "431")

        let walkLeg = Leg(
            startTime: tripStart, endTime: walkEnd, mode: "WALK",
            routeType: nil, routeColor: nil, routeTextColor: nil, route: nil, agencyName: nil,
            from: Place(name: "Home", lon: -122.29, lat: 47.49, vertexType: "NORMAL"),
            to: boardStop,
            legGeometry: LegGeometry(points: "AA@@", length: 4),
            distance: 320, transitLeg: false, duration: 180, realTime: nil,
            streetNames: nil, pathway: nil, steps: nil, headsign: nil, intermediateStops: nil
        )

        let busLeg = Leg(
            startTime: busStart, endTime: busEnd, mode: "BUS",
            routeType: .bus, routeColor: "9C2136", routeTextColor: "FFFFFF",
            route: "C Line", agencyName: "Metro Transit",
            from: boardStop, to: alightStop,
            legGeometry: LegGeometry(points: "AA@@", length: 4),
            distance: 9000, transitLeg: true, duration: 1800, realTime: true,
            streetNames: nil, pathway: nil, steps: nil, headsign: "Downtown Seattle",
            intermediateStops: (1...5).map {
                Place(name: "Stop \($0)", lon: -122.3, lat: 47.5, vertexType: "STOP")
            },
            departureDelay: 0, arrivalDelay: 0
        )

        let finalWalkLeg = Leg(
            startTime: busEnd, endTime: finalWalkEnd, mode: "WALK",
            routeType: nil, routeColor: nil, routeTextColor: nil, route: nil, agencyName: nil,
            from: alightStop,
            to: Place(name: "Climate Pledge Arena", lon: -122.354, lat: 47.622, vertexType: "NORMAL"),
            legGeometry: LegGeometry(points: "AA@@", length: 4),
            distance: 145, transitLeg: false, duration: 120, realTime: nil,
            streetNames: nil, pathway: nil, steps: nil, headsign: nil, intermediateStops: nil
        )

        return Itinerary(
            duration: Int(finalWalkEnd.timeIntervalSince(tripStart)),
            startTime: tripStart,
            endTime: finalWalkEnd,
            walkTime: 300, transitTime: 1800, waitingTime: 240,
            walkDistance: 465, walkLimitExceeded: false,
            elevationLost: 0, elevationGained: 0,
            transfers: 0,
            legs: [walkLeg, busLeg, finalWalkLeg]
        )
    }

    func progress(at offset: TimeInterval) -> TripProgress {
        TripProgress(itinerary: makeItinerary(), now: tripStart.addingTimeInterval(offset))
    }

    // MARK: - Phase

    @Test func phaseBeforeTripStarts() {
        let progress = progress(at: -240)
        #expect(progress.phase == .notStarted)
        #expect(progress.secondsUntilStart == 240)
    }

    @Test func phaseWhileWalking() {
        #expect(progress(at: 60).phase == .walking(legIndex: 0))
    }

    @Test func phaseWhileWaitingAtStop() {
        // The walk is done but boarding hasn't happened: a distinct state, not a leg.
        #expect(progress(at: 300).phase == .waiting(boardingLegIndex: 1))
    }

    @Test func phaseWhileRiding() {
        #expect(progress(at: 1000).phase == .riding(legIndex: 1))
    }

    @Test func phaseDuringFinalWalk() {
        #expect(progress(at: 2280).phase == .walking(legIndex: 2))
    }

    @Test func phaseAfterArrival() {
        #expect(progress(at: 3000).phase == .arrived)
    }

    // MARK: - Rows

    @Test func noRowIsCurrentBeforeTheTripStarts() {
        // "No pip is green yet."
        let rows = progress(at: -240).rows
        #expect(rows.allSatisfy { $0.state != .current })
    }

    @Test func exactlyOneCurrentRowDuringTheTrip() {
        for offset in [60.0, 300, 1000, 2280] {
            let currentRows = progress(at: offset).rows.filter { $0.state == .current }
            #expect(currentRows.count == 1, "expected one current row at offset \(offset)")
        }
    }

    @Test func transitLegExpandsIntoBoardAndGetOffRows() {
        let ids = progress(at: -240).rows.map(\.id)
        #expect(ids == ["walk-0", "board-1", "getoff-1", "walk-2", "arrive"])
    }

    @Test func ridingInsertsASyntheticRideRow() {
        let rows = progress(at: 1000).rows
        #expect(rows.map(\.id) == ["walk-0", "board-1", "ride-1", "getoff-1", "walk-2", "arrive"])

        // The board row collapses to done once aboard; the ride row is the one now.
        #expect(rows.first { $0.id == "board-1" }?.state == .done)
        #expect(rows.first { $0.id == "ride-1" }?.state == .current)
    }

    @Test func waitingMakesTheBoardRowCurrent() {
        let rows = progress(at: 300).rows
        #expect(rows.first { $0.id == "board-1" }?.state == .current)
        #expect(rows.first { $0.id == "walk-0" }?.state == .done)
    }

    // MARK: - Rider Questions

    @Test func waitAfterWalkLeg() {
        #expect(progress(at: 0).waitAfterLeg(at: 0) == 240)
        #expect(progress(at: 0).waitAfterLeg(at: 1) == nil) // contiguous legs
    }

    @Test func nextBoardingCountsTheCurrentLegOnlyUntilTheRiderIsAtTheStop() {
        // Pre-trip and while walking toward the stop, the upcoming boarding is
        // the answer to "what's next."
        #expect(progress(at: -240).nextBoardingIndex == 1)
        #expect(progress(at: 60).nextBoardingIndex == 1)
        // Waiting at the stop or riding, that boarding is already the current
        // activity, and no later boarding exists on this itinerary.
        #expect(progress(at: 300).nextBoardingIndex == nil)
        #expect(progress(at: 1000).nextBoardingIndex == nil)
        #expect(progress(at: 2280).nextBoardingIndex == nil)
        #expect(progress(at: 3000).nextBoardingIndex == nil)
    }

    private func makeTransitEndingItinerary() -> Itinerary {
        let base = makeItinerary()
        let busLeg = base.legs[1]
        return Itinerary(
            duration: Int(busLeg.endTime.timeIntervalSince(tripStart)),
            startTime: tripStart,
            endTime: busLeg.endTime,
            walkTime: 180, transitTime: 1800, waitingTime: 240,
            walkDistance: 320, walkLimitExceeded: false,
            elevationLost: 0, elevationGained: 0,
            transfers: 0,
            legs: [base.legs[0], busLeg]
        )
    }

    @Test func nextBoardingIsNilAfterArrivingOnFinalTransitLeg() {
        let transitEnding = makeTransitEndingItinerary()
        let arrived = TripProgress(itinerary: transitEnding, now: transitEnding.endTime.addingTimeInterval(60))

        #expect(arrived.phase == .arrived)
        #expect(arrived.nextBoardingIndex == nil)
    }

    @Test func nextBoardingIsNilAfterArrivingWithShortFilteredFinalWalk() {
        let base = makeItinerary()
        let busLeg = base.legs[1]
        let shortWalkEnd = busLeg.endTime.addingTimeInterval(45)
        let shortFinalWalk = Leg(
            startTime: busLeg.endTime, endTime: shortWalkEnd, mode: "WALK",
            routeType: nil, routeColor: nil, routeTextColor: nil, route: nil, agencyName: nil,
            from: busLeg.to,
            to: Place(name: "Destination", lon: -122.331, lat: 47.611, vertexType: "NORMAL"),
            legGeometry: LegGeometry(points: "AA@@", length: 4),
            distance: 50, transitLeg: false, duration: 45, realTime: nil,
            streetNames: nil, pathway: nil, steps: nil, headsign: nil, intermediateStops: nil
        )
        let itinerary = Itinerary(
            duration: Int(shortWalkEnd.timeIntervalSince(tripStart)),
            startTime: tripStart,
            endTime: shortWalkEnd,
            walkTime: 225, transitTime: 1800, waitingTime: 240,
            walkDistance: 370, walkLimitExceeded: false,
            elevationLost: 0, elevationGained: 0,
            transfers: 0,
            legs: [base.legs[0], busLeg, shortFinalWalk]
        )

        let arrived = TripProgress(itinerary: itinerary, now: shortWalkEnd.addingTimeInterval(60))
        #expect(arrived.legs.last?.transitLeg == true)
        #expect(arrived.phase == .arrived)
        #expect(arrived.nextBoardingIndex == nil)
    }

    @Test
    @MainActor
    func arrivedTipFooterShowsLastStepOnTransitEndingItinerary() throws {
        let transitEnding = makeTransitEndingItinerary()
        let arrived = TripProgress(itinerary: transitEnding, now: transitEnding.endTime.addingTimeInterval(60))
        let trip = Trip(
            origin: TestHelpers.location(title: "Home"),
            destination: TestHelpers.location(title: "3rd Ave & Virginia St"),
            itinerary: transitEnding
        )
        let view = TipContentView(trip: trip, progress: arrived, focusedLegIndex: .constant(nil))
        let texts = try view.inspect().findAll(ViewType.Text.self).compactMap { try? $0.string() }

        #expect(texts.contains(OTPLoc("rail.last_step", comment: "")))
        #expect(!texts.contains { $0.contains("C Line") })
    }

    @Test func stopsRemainingCountsDownAsTheRideElapses() {
        // 6 stops total (5 intermediate + alighting).
        #expect(progress(at: 300).stopsRemaining(onLegAt: 1) == 6)
        // Halfway through the ride, half the stops are behind the rider.
        #expect(progress(at: 420 + 900).stopsRemaining(onLegAt: 1) == 3)
        // Near the end there is always at least one stop left.
        #expect(progress(at: 420 + 1790).stopsRemaining(onLegAt: 1) == 1)
        // Walking legs have no stop count.
        #expect(progress(at: 300).stopsRemaining(onLegAt: 0) == nil)
    }

    @Test func sameStopTransferComparesStopIDs() {
        var progress = self.progress(at: 0)
        // Bus alights at 1_431; the final walk starts there, but it's not transit-to-transit.
        #expect(progress.isSameStopTransfer(fromLegAt: 0) == false)

        // Build a two-bus itinerary where leg 0 ends where leg 1 begins.
        let itinerary = makeItinerary()
        let sharedStop = itinerary.legs[1].to
        let secondBus = Leg(
            startTime: itinerary.legs[1].endTime.addingTimeInterval(360),
            endTime: itinerary.legs[1].endTime.addingTimeInterval(840),
            mode: "BUS", routeType: .bus, routeColor: "F0A83C", routeTextColor: nil,
            route: "2", agencyName: "Metro Transit",
            from: sharedStop,
            to: Place(name: "1st Ave N & Republican St", lon: -122.355, lat: 47.623, vertexType: "STOP"),
            legGeometry: LegGeometry(points: "AA@@", length: 4),
            distance: 2000, transitLeg: true, duration: 480, realTime: nil,
            streetNames: nil, pathway: nil, steps: nil, headsign: "W Queen Anne", intermediateStops: nil
        )
        let transferItinerary = Itinerary(
            duration: 3000, startTime: tripStart, endTime: secondBus.endTime,
            walkTime: 180, transitTime: 2280, waitingTime: 600,
            walkDistance: 320, walkLimitExceeded: false,
            elevationLost: 0, elevationGained: 0, transfers: 1,
            legs: [itinerary.legs[0], itinerary.legs[1], secondBus]
        )
        progress = TripProgress(itinerary: transferItinerary, now: tripStart)
        #expect(progress.isSameStopTransfer(fromLegAt: 1) == true)
    }

    @Test func currentStepAdvancesWithElapsedTime() {
        // Give the first walk leg two equal-weight steps.
        let itinerary = makeItinerary()
        var legs = itinerary.legs
        let walk = legs[0]
        legs[0] = Leg(
            startTime: walk.startTime, endTime: walk.endTime, mode: walk.mode,
            routeType: nil, routeColor: nil, routeTextColor: nil, route: nil, agencyName: nil,
            from: walk.from, to: walk.to, legGeometry: walk.legGeometry,
            distance: walk.distance, transitLeg: false, duration: walk.duration, realTime: nil,
            streetNames: nil, pathway: nil,
            steps: [
                Step(distance: 100, streetName: "45th Ave SW", relativeDirection: "DEPART",
                     elevationChange: nil, lon: -122.3, lat: 47.5),
                Step(distance: 120, streetName: "SW Myrtle St", relativeDirection: "RIGHT",
                     elevationChange: nil, lon: -122.3, lat: 47.5)
            ],
            headsign: nil, intermediateStops: nil
        )
        let stepped = Itinerary(
            duration: itinerary.duration, startTime: itinerary.startTime, endTime: itinerary.endTime,
            walkTime: itinerary.walkTime, transitTime: itinerary.transitTime,
            waitingTime: itinerary.waitingTime, walkDistance: itinerary.walkDistance,
            walkLimitExceeded: false, elevationLost: 0, elevationGained: 0,
            transfers: itinerary.transfers, legs: legs
        )

        // First half of the 180s walk → first step; second half → second step.
        let early = TripProgress(itinerary: stepped, now: tripStart.addingTimeInterval(30))
        #expect(early.currentStep(onLegAt: 0)?.streetName == "45th Ave SW")

        let late = TripProgress(itinerary: stepped, now: tripStart.addingTimeInterval(150))
        #expect(late.currentStep(onLegAt: 0)?.streetName == "SW Myrtle St")

        // Legs without steps have no current step.
        #expect(early.currentStep(onLegAt: 1) == nil)
    }

    // MARK: - Progress Bar

    @Test func segmentsAreProportionalAndFill() {
        let segments = progress(at: 90).segments
        #expect(segments.count == 3)
        #expect(abs(segments.map(\.widthFraction).reduce(0, +) - 1.0) < 0.001)

        // Half the first walk is behind the rider; nothing else is.
        #expect(abs(segments[0].fillFraction - 0.5) < 0.01)
        #expect(segments[1].fillFraction == 0)
        #expect(segments[1].isTransit)
        #expect(segments[2].fillFraction == 0)

        // Before start, during stop wait, and after arrival.
        #expect(progress(at: -240).segments.allSatisfy { $0.fillFraction == 0 })
        let waiting = progress(at: 300).segments
        #expect(waiting[0].fillFraction == 1)
        #expect(waiting[1].fillFraction == 0)
        #expect(waiting[2].fillFraction == 0)
        #expect(progress(at: 3000).segments.allSatisfy { $0.fillFraction == 1 })
    }

    @Test func lateEarlierRideKeepsDownstreamWalkAndSegmentsUpcoming() throws {
        // Delayed first bus (300s..2100s) runs past both the scheduled second bus
        // (1100s..1500s) and the final walk (1500s..1700s).
        let base = makeItinerary()
        let bus1Start = tripStart.addingTimeInterval(300)
        let bus1End = tripStart.addingTimeInterval(2100)
        let bus2Start = tripStart.addingTimeInterval(1100)
        let bus2End = tripStart.addingTimeInterval(1500)
        let finalWalkEnd = tripStart.addingTimeInterval(1700)

        let stopA = base.legs[1].from
        let stopB = base.legs[1].to
        let stopC = Place(name: "Westlake", lon: -122.337, lat: 47.611, vertexType: "STOP")

        let walkToBus1 = Leg(
            startTime: tripStart, endTime: bus1Start, mode: "WALK",
            routeType: nil, routeColor: nil, routeTextColor: nil, route: nil, agencyName: nil,
            from: base.legs[0].from, to: stopA,
            legGeometry: LegGeometry(points: "AA@@", length: 4),
            distance: 200, transitLeg: false, duration: 300, realTime: nil,
            streetNames: nil, pathway: nil, steps: nil, headsign: nil, intermediateStops: nil
        )
        let delayedBus1 = Leg(
            startTime: bus1Start, endTime: bus1End, mode: "BUS",
            routeType: .bus, routeColor: "FDB71A", routeTextColor: "000000",
            route: "33", agencyName: "Metro Transit",
            from: stopA, to: stopB,
            legGeometry: LegGeometry(points: "AA@@", length: 4),
            distance: 4000, transitLeg: true, duration: 1800, realTime: true,
            streetNames: nil, pathway: nil, steps: nil, headsign: "Downtown",
            intermediateStops: nil, departureDelay: 900, arrivalDelay: 900
        )
        let scheduledBus2 = Leg(
            startTime: bus2Start, endTime: bus2End, mode: "BUS",
            routeType: .bus, routeColor: "9C2136", routeTextColor: "FFFFFF",
            route: "D Line", agencyName: "Metro Transit",
            from: stopB, to: stopC,
            legGeometry: LegGeometry(points: "AA@@", length: 4),
            distance: 3000, transitLeg: true, duration: 400, realTime: false,
            streetNames: nil, pathway: nil, steps: nil, headsign: "Ballard",
            intermediateStops: nil
        )
        let finalWalk = Leg(
            startTime: bus2End, endTime: finalWalkEnd, mode: "WALK",
            routeType: nil, routeColor: nil, routeTextColor: nil, route: nil, agencyName: nil,
            from: stopC, to: base.legs[2].to,
            legGeometry: LegGeometry(points: "AA@@", length: 4),
            distance: 180, transitLeg: false, duration: 200, realTime: nil,
            streetNames: nil, pathway: nil, steps: nil, headsign: nil, intermediateStops: nil
        )

        let itinerary = Itinerary(
            duration: Int(bus1End.timeIntervalSince(tripStart)),
            startTime: tripStart, endTime: bus1End,
            walkTime: 500, transitTime: 2200, waitingTime: 0,
            walkDistance: 380, walkLimitExceeded: false,
            elevationLost: 0, elevationGained: 0, transfers: 1,
            legs: [walkToBus1, delayedBus1, scheduledBus2, finalWalk]
        )

        // Rider is still aboard delayed bus 1, after the scheduled end of bus 2 and the final walk.
        let progress = TripProgress(itinerary: itinerary, now: finalWalkEnd.addingTimeInterval(60))
        #expect(progress.phase == .riding(legIndex: 1))

        let rows = progress.rows
        #expect(try #require(rows.first { $0.id == "walk-0" }).state == .done)
        #expect(try #require(rows.first { $0.id == "board-1" }).state == .done)
        #expect(try #require(rows.first { $0.id == "ride-1" }).state == .current)
        #expect(try #require(rows.first { $0.id == "getoff-1" }).state == .upcoming)
        #expect(try #require(rows.first { $0.id == "board-2" }).state == .upcoming)
        #expect(try #require(rows.first { $0.id == "getoff-2" }).state == .upcoming)
        #expect(try #require(rows.first { $0.id == "walk-3" }).state == .upcoming)

        let segments = progress.segments
        #expect(segments[0].fillFraction == 1)
        #expect(segments[1].fillFraction > 0 && segments[1].fillFraction < 1)
        #expect(segments[2].fillFraction == 0)
        #expect(segments[3].fillFraction == 0)
    }

    @Test func lateEarlierRideKeepsDownstreamRentalPickupAndSegmentUpcoming() throws {
        // Delayed bus (180s..1500s) runs past a downstream rental bike leg (900s..1300s).
        let rental = makeRentalItinerary()
        let busStart = tripStart.addingTimeInterval(180)
        let busEnd = tripStart.addingTimeInterval(1500)
        let rentalStart = tripStart.addingTimeInterval(900)
        let rentalEnd = tripStart.addingTimeInterval(1300)

        let delayedBus = Leg(
            startTime: busStart, endTime: busEnd, mode: "BUS",
            routeType: .bus, routeColor: "FDB71A", routeTextColor: "000000",
            route: "33", agencyName: "Metro Transit",
            from: rental.legs[0].to, to: rental.legs[1].from,
            legGeometry: LegGeometry(points: "AA@@", length: 4),
            distance: 3000, transitLeg: true, duration: 1320, realTime: true,
            streetNames: nil, pathway: nil, steps: nil, headsign: "Downtown",
            intermediateStops: nil, departureDelay: 600, arrivalDelay: 600
        )
        let downstreamRental = Leg(
            startTime: rentalStart, endTime: rentalEnd, mode: "BICYCLE",
            routeType: nil, routeColor: nil, routeTextColor: nil, route: nil, agencyName: nil,
            from: rental.legs[1].from, to: rental.legs[1].to,
            legGeometry: LegGeometry(points: "AA@@", length: 4),
            distance: 1500, transitLeg: false, duration: 400, realTime: nil,
            streetNames: nil, pathway: nil, steps: nil, headsign: nil, intermediateStops: nil,
            rentedBike: true
        )

        let itinerary = Itinerary(
            duration: Int(busEnd.timeIntervalSince(tripStart)),
            startTime: tripStart, endTime: busEnd,
            walkTime: 180, transitTime: 1320, waitingTime: 0,
            walkDistance: 250, walkLimitExceeded: false,
            elevationLost: 0, elevationGained: 0, transfers: 0,
            legs: [rental.legs[0], delayedBus, downstreamRental]
        )

        // Rider is still aboard the delayed bus, past the rental's scheduled start and end.
        let progress = TripProgress(itinerary: itinerary, now: rentalEnd.addingTimeInterval(30))
        #expect(progress.phase == .riding(legIndex: 1))

        let rows = progress.rows
        #expect(try #require(rows.first { $0.id == "pickup-2" }).state == .upcoming)
        #expect(try #require(rows.first { $0.id == "dropoff-2" }).state == .upcoming)
        #expect(progress.segments[2].fillFraction == 0)
    }

    // MARK: - Real-Time Status

    @Test func realTimeStatusMapping() {
        #expect(RealTimeStatus(realTime: nil, delaySeconds: nil) == .scheduled)
        #expect(RealTimeStatus(realTime: false, delaySeconds: 300) == .scheduled)
        #expect(RealTimeStatus(realTime: true, delaySeconds: 20) == .onTime)
        #expect(RealTimeStatus(realTime: true, delaySeconds: 420) == .late(minutes: 7))
        #expect(RealTimeStatus(realTime: true, delaySeconds: -120) == .early(minutes: 2))
    }

    @Test func legDelayFieldsDecodeFromRESTPayload() throws {
        let json = """
        {
            "startTime": 1753000000000,
            "endTime": 1753001800000,
            "mode": "BUS",
            "route": "C Line",
            "from": {"name": "A", "lon": -122.3, "lat": 47.5, "vertexType": "STOP"},
            "to": {"name": "B", "lon": -122.33, "lat": 47.61, "vertexType": "STOP"},
            "legGeometry": {"points": "AA@@", "length": 4},
            "distance": 9000,
            "transitLeg": true,
            "duration": 1800,
            "realTime": true,
            "departureDelay": 420,
            "arrivalDelay": 380
        }
        """
        let leg = try JSONDecoder.otpDecoder().decode(Leg.self, from: Data(json.utf8))
        #expect(leg.departureDelay == 420)
        #expect(leg.arrivalDelay == 380)
        #expect(leg.departureStatus == .late(minutes: 7))
        #expect(leg.arrivalStatus == .late(minutes: 6))
    }

    // MARK: - Rental legs

    /// Walk 3m to the vehicle → (optional gap) → ride the rental 10m → walk 2m to
    /// the destination. A gap models the sub-minute approach walk that
    /// `relevantLegs` merges away, leaving a hole before the ride starts.
    func makeRentalItinerary(pickupGap: TimeInterval = 0) -> Itinerary {
        let walkEnd = tripStart.addingTimeInterval(180)
        let rideStart = walkEnd.addingTimeInterval(pickupGap)
        let rideEnd = rideStart.addingTimeInterval(600)
        let arrivalTime = rideEnd.addingTimeInterval(120)

        let vehiclePlace = Place(name: "Default vehicle type", lon: -122.34, lat: 47.615,
                                 vertexType: "BIKESHARE", bikeShareId: "lime_seattle:abc")
        let dropoffPlace = Place(name: "3rd Ave & Pine St", lon: -122.33, lat: 47.61,
                                 vertexType: "BIKESHARE", bikeShareId: "pronto:BT-01")

        let walkLeg = Leg(
            startTime: tripStart, endTime: walkEnd, mode: "WALK",
            routeType: nil, routeColor: nil, routeTextColor: nil, route: nil, agencyName: nil,
            from: Place(name: "Home", lon: -122.35, lat: 47.62, vertexType: "NORMAL"),
            to: vehiclePlace,
            legGeometry: LegGeometry(points: "AA@@", length: 4),
            distance: 250, transitLeg: false, duration: 180, realTime: nil,
            streetNames: nil, pathway: nil, steps: nil, headsign: nil, intermediateStops: nil,
            rentedBike: false
        )

        let rideLeg = Leg(
            startTime: rideStart, endTime: rideEnd, mode: "BICYCLE",
            routeType: nil, routeColor: nil, routeTextColor: nil, route: nil, agencyName: nil,
            from: vehiclePlace, to: dropoffPlace,
            legGeometry: LegGeometry(points: "AA@@", length: 4),
            distance: 2100, transitLeg: false, duration: 600, realTime: nil,
            streetNames: nil, pathway: nil, steps: nil, headsign: nil, intermediateStops: nil,
            rentedBike: true
        )

        let finalWalkLeg = Leg(
            startTime: rideEnd, endTime: arrivalTime, mode: "WALK",
            routeType: nil, routeColor: nil, routeTextColor: nil, route: nil, agencyName: nil,
            from: dropoffPlace,
            to: Place(name: "Pike Place Market", lon: -122.34, lat: 47.609, vertexType: "NORMAL"),
            legGeometry: LegGeometry(points: "AA@@", length: 4),
            distance: 140, transitLeg: false, duration: 120, realTime: nil,
            streetNames: nil, pathway: nil, steps: nil, headsign: nil, intermediateStops: nil,
            rentedBike: false
        )

        return Itinerary(
            duration: Int(arrivalTime.timeIntervalSince(tripStart)),
            startTime: tripStart,
            endTime: arrivalTime,
            walkTime: 300, transitTime: 0, waitingTime: 0,
            walkDistance: 390, walkLimitExceeded: false,
            elevationLost: 0, elevationGained: 0,
            transfers: 0,
            legs: [walkLeg, rideLeg, finalWalkLeg]
        )
    }

    func rentalProgress(at offset: TimeInterval) -> TripProgress {
        TripProgress(itinerary: makeRentalItinerary(), now: tripStart.addingTimeInterval(offset))
    }

    @Test func rentalRideCountsAsRiding() {
        // 180s..780s is the ride window.
        #expect(rentalProgress(at: 400).phase == .riding(legIndex: 1))
    }

    @Test func gapBeforeRentalRideIsWaitingAtThePickup() throws {
        // Walk ends at 180s, ride starts at 300s: the rider is approaching the
        // parked vehicle. Classifying this as .walking would point the tip at the
        // rental leg's full ride distance and leave the rail with no current row.
        let progress = TripProgress(
            itinerary: makeRentalItinerary(pickupGap: 120),
            now: tripStart.addingTimeInterval(240)
        )

        #expect(progress.phase == .waiting(boardingLegIndex: 1))

        let currentRows = progress.rows.filter { $0.state == .current }
        #expect(currentRows.map(\.kind) == [.pickUpVehicle(legIndex: 1)])
        #expect(progress.localizedActivityName == OTPLoc("rail.pick_up_bike", comment: ""))
    }

    @Test func rentalLegProducesPickupRideAndDropoffRows() {
        let rows = rentalProgress(at: 400).rows
        let kinds = rows.map(\.kind)

        #expect(kinds.contains(.pickUpVehicle(legIndex: 1)))
        #expect(kinds.contains(.rideRental(legIndex: 1)))
        #expect(kinds.contains(.dropOffVehicle(legIndex: 1)))

        // Exactly one current row: the synthetic riding row.
        let currentRows = rows.filter { $0.state == .current }
        #expect(currentRows.map(\.kind) == [.rideRental(legIndex: 1)])
    }

    @Test func rentalRideRowAbsentWhenNotRiding() {
        let kinds = rentalProgress(at: 60).rows.map(\.kind)
        #expect(!kinds.contains(.rideRental(legIndex: 1)))
        #expect(kinds.contains(.pickUpVehicle(legIndex: 1)))
    }

    @Test func rentalActivityNameIsRentalSpecific() {
        let name = rentalProgress(at: 400).localizedActivityName
        #expect(name == OTPLoc("rail.now_riding_rental", comment: ""))
    }

    @Test func rentalSegmentIsMarkedRental() {
        let segments = rentalProgress(at: 400).segments
        #expect(segments[1].isRental)
        #expect(!segments[1].isTransit)
        #expect(!segments[0].isRental)
    }

    @Test func stopsRemainingIsNilForRentalLegs() {
        #expect(rentalProgress(at: 400).stopsRemaining(onLegAt: 1) == nil)
    }

    @Test func placeholderVehicleNameNeverSurfaces() {
        let itinerary = makeRentalItinerary()
        // The walk leg ends at the vehicle, whose feed name is the placeholder.
        #expect(itinerary.legs[0].riderFacingToName == OTPLoc("place.rental_bike", comment: ""))
        // Real names pass through untouched.
        #expect(itinerary.legs[1].riderFacingToName == "3rd Ave & Pine St")
    }

    @Test func legsNeverMergeAcrossARentalBoundary() {
        let itinerary = makeRentalItinerary()
        // relevantLegs must keep the rental ride distinct from its neighbors.
        #expect(itinerary.relevantLegs.filter(\.isRentalRide).count == 1)
        #expect(!Leg.shouldMergeLegs(leg1: itinerary.legs[0], leg2: itinerary.legs[1]))
        #expect(!Leg.shouldMergeLegs(leg1: itinerary.legs[1], leg2: itinerary.legs[2]))
    }
}
