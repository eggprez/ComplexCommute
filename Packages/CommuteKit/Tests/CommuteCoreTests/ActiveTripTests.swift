import Foundation
import Testing
@testable import CommuteCore

private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

// Home --drive--> Station A --transit--> Station B --walk--> Office, spaced far apart.
private let home = Waypoint(name: "Home", coordinate: Coordinate(latitude: 40.70, longitude: -74.10))
private let stationA = Waypoint(name: "Station A", coordinate: Coordinate(latitude: 40.72, longitude: -74.05), kind: .stop(feedID: "f", stopID: "A"))
private let stationB = Waypoint(name: "Station B", coordinate: Coordinate(latitude: 40.75, longitude: -73.99), kind: .stop(feedID: "f", stopID: "B"))
private let office = Waypoint(name: "Office", coordinate: Coordinate(latitude: 40.755, longitude: -73.985))
private let template = TripTemplate(waypoints: [home, stationA, stationB, office], modes: [.drive, .transit, .walk])

private func ride(_ route: String, board: TimeInterval, alight: TimeInterval, delay: TimeInterval = 0) -> Ride {
    Ride(routeName: route, boardStopName: "Station A", alightStopName: "Station B",
         scheduledBoard: t0 + board, board: t0 + board + delay, alight: t0 + alight + delay)
}

/// Drive 10 min, train at +15 (20 min ride), walk 5 min. Legs are numbered from `first`, as the planner does for a partial template.
private func itinerary(train: TimeInterval = 900, route: String = "A", delay: TimeInterval = 0, from first: Int = 0, driveStart: TimeInterval = 300) -> Itinerary {
    let all = [
        Leg(segmentIndex: 0, from: home, to: stationA, option: LegOption(mode: .drive, departure: t0 + driveStart, arrival: t0 + driveStart + 600)),
        Leg(segmentIndex: 1, from: stationA, to: stationB, option: LegOption(mode: .transit, departure: t0 + train + delay, arrival: t0 + train + 1200 + delay,
                                                                           rides: [ride(route, board: train, alight: train + 1200, delay: delay)])),
        Leg(segmentIndex: 2, from: stationB, to: office, option: LegOption(mode: .walk, departure: t0 + train + 1200 + delay, arrival: t0 + train + 1500 + delay)),
    ]
    return Itinerary(legs: all[first...].enumerated().map { offset, leg in
        var leg = leg
        leg.segmentIndex = offset
        return leg
    })
}

@Suite struct ActiveTripTests {
    @Test func requiresAnItineraryThatCoversTheTemplate() {
        #expect(ActiveTrip(template: template, itinerary: itinerary()) != nil)
        #expect(ActiveTrip(template: template, itinerary: itinerary(from: 1)) == nil)
    }

    @Test func replansTheDriveFromTheCurrentLocationAndStopsDelayingOnceMoving() throws {
        // Leaving in 50 minutes: early enough that sitting at home doesn't count as setting out.
        var trip = try #require(ActiveTrip(template: template, itinerary: itinerary(train: 3_600, driveStart: 3_000)))
        trip.update(location: home.coordinate, now: t0)
        let waiting = try #require(trip.replanRequest(location: home.coordinate, now: t0))
        #expect(waiting.firstSegment == 0)
        #expect(waiting.canDelayDeparture)
        #expect(waiting.template.modes == [.drive, .transit, .walk])
        #expect(waiting.template.waypoints.first?.kind == .currentLocation)

        let onTheRoad = Coordinate(latitude: 40.71, longitude: -74.08)
        let moved1 = trip.update(location: onTheRoad, now: t0 + 400)
        #expect(!moved1)
        #expect(trip.isMoving)
        let driving = try #require(trip.replanRequest(location: onTheRoad, now: t0 + 400))
        #expect(!driving.canDelayDeparture)
        #expect(driving.template.waypoints.first?.coordinate == onTheRoad)
    }

    @Test func wellAheadOfTimeOnlyGettingClearOfTheStartCountsAsSettingOut() throws {
        var trip = try #require(ActiveTrip(template: template, itinerary: itinerary(train: 3_600, driveStart: 3_000)))
        trip.update(location: home.coordinate, now: t0)
        #expect(trip.canMarkLeaving)

        // 0.1 mi down the street: still just pottering about.
        trip.update(location: home.coordinate.offset(northMeters: 160), now: t0 + 60)
        #expect(!trip.isMoving)

        // 0.2 mi: on the way.
        trip.update(location: home.coordinate.offset(northMeters: 320), now: t0 + 120)
        #expect(trip.isMoving)
        #expect(!trip.canMarkLeaving)
    }

    @Test func withinTwentyMinutesOfLeavingTheTripIsTakenAsStarted() throws {
        var trip = try #require(ActiveTrip(template: template, itinerary: itinerary(train: 3_600, driveStart: 3_000)))
        trip.update(location: home.coordinate, now: t0)
        #expect(!trip.isMoving)

        // Twenty-one minutes out, still at home: waiting.
        trip.update(location: home.coordinate, now: t0 + 3_000 - 21 * 60)
        #expect(!trip.isMoving)

        // Twenty minutes out: no need to walk anywhere first.
        trip.update(location: home.coordinate, now: t0 + 3_000 - 20 * 60)
        #expect(trip.isMoving)
        #expect(try #require(trip.replanRequest(location: home.coordinate, now: t0 + 1_800)).canDelayDeparture == false)
    }

    @Test func sayingImLeavingStartsTheTripFromNow() throws {
        var trip = try #require(ActiveTrip(template: template, itinerary: itinerary(train: 3_600, driveStart: 3_000)))
        trip.update(location: home.coordinate, now: t0)
        trip.markLeaving()
        #expect(trip.isMoving)
        let request = try #require(trip.replanRequest(location: home.coordinate, now: t0 + 10))
        #expect(request.departure == t0 + 10)
        #expect(!request.canDelayDeparture)
    }

    @Test func leavingEarlyIsOnlyOfferedBeforeADriveOrWalk() throws {
        var trip = try #require(ActiveTrip(template: template, itinerary: itinerary(train: 3_600, driveStart: 3_000)))
        trip.markArrived(now: t0)
        #expect(trip.currentLeg?.mode == .transit)
        #expect(!trip.canMarkLeaving)
    }

    @Test func aTripStartedHoursAheadReplansFromItsOwnTimeNotTheClock() throws {
        // Started at night for a morning train: re-planning from midnight would swap it for the night buses.
        let morning: TimeInterval = 8 * 3_600
        var trip = try #require(ActiveTrip(template: template, itinerary: itinerary(train: morning + 900, driveStart: morning + 300)))
        trip.update(location: home.coordinate, now: t0)
        let athome = try #require(trip.replanRequest(location: home.coordinate, now: t0))
        #expect(athome.departure == t0 + morning + 300 - ActiveTrip.replanLookahead)
        #expect(athome.canDelayDeparture)

        // Once the rider sets out, what's left starts now.
        let onTheRoad = Coordinate(latitude: 40.71, longitude: -74.08)
        trip.update(location: onTheRoad, now: t0 + 60)
        #expect(try #require(trip.replanRequest(location: onTheRoad, now: t0 + 60)).departure == t0 + 60)
    }

    @Test func waitingAtTheStationHoursAheadReplansFromTheTrainsTime() throws {
        let morning: TimeInterval = 8 * 3_600
        var trip = try #require(ActiveTrip(template: template, itinerary: itinerary(train: morning + 900, driveStart: morning + 300)))
        trip.update(location: stationA.coordinate, now: t0)
        #expect(trip.currentSegment == 1)
        let waiting = try #require(trip.replanRequest(location: stationA.coordinate, now: t0))
        #expect(waiting.departure == t0 + morning + 900 - ActiveTrip.replanLookahead)
    }

    @Test func advancesByProximityAndAssumesBoardingWhenTheTrainLeaves() throws {
        var trip = try #require(ActiveTrip(template: template, itinerary: itinerary()))
        let moved2 = trip.update(location: stationA.coordinate, now: t0 + 850)
        #expect(moved2)
        #expect(trip.currentSegment == 1)
        #expect(!trip.hasBoarded)

        // Waiting on the platform: the whole rest of the trip is still open, starting from this station.
        let waiting = try #require(trip.replanRequest(location: stationA.coordinate, now: t0 + 850))
        #expect(waiting.firstSegment == 1)
        #expect(waiting.template.waypoints.map(\.name) == ["Station A", "Station B", "Office"])

        // Underground with no fix: the clock says the train has gone, so the ride is fixed and only the walk re-plans.
        trip.update(location: nil, now: t0 + 940)
        #expect(trip.hasBoarded)
        #expect(trip.currentRide(at: t0 + 940)?.routeName == "A")
        let riding = try #require(trip.replanRequest(location: nil, now: t0 + 940))
        #expect(riding.firstSegment == 2)
        #expect(riding.departure == t0 + 2100)
        #expect(riding.template.modes == [.walk])
    }

    @Test func aGenerousRadiusAppliesOnlyWhenTheTrainIsDueIn() throws {
        var trip = try #require(ActiveTrip(template: template, itinerary: itinerary()))
        trip.update(location: stationA.coordinate, now: t0 + 850)
        trip.update(location: nil, now: t0 + 940)
        let surfaced = Coordinate(latitude: 40.7535, longitude: -73.99) // ~390 m from Station B's pin
        let moved3 = trip.update(location: surfaced, now: t0 + 1500)
        #expect(!moved3)
        // A minute out the train can be passing right under there: still not off it.
        let early = trip.update(location: surfaced, now: t0 + 2050)
        #expect(!early)
        let moved4 = trip.update(location: surfaced, now: t0 + 2110)
        #expect(moved4)
        #expect(trip.currentLeg?.mode == .walk)
    }

    @Test func keepsFollowingTheSameTrainAndPicksUpItsDelay() throws {
        var trip = try #require(ActiveTrip(template: template, itinerary: itinerary()))
        let request = try #require(trip.replanRequest(location: home.coordinate, now: t0))
        trip.apply([itinerary(delay: 120), itinerary(train: 1500)], for: request)
        #expect(trip.notice == nil)
        #expect(trip.legs[1].option.rides.first?.board == t0 + 1020)
        #expect(trip.arrival == t0 + 900 + 1500 + 120)
    }

    @Test func switchesPlansWhenTheTrainCanNoLongerBeCaught() throws {
        var trip = try #require(ActiveTrip(template: template, itinerary: itinerary()))
        let request = try #require(trip.replanRequest(location: home.coordinate, now: t0 + 700))
        trip.apply([itinerary(train: 1500)], for: request)
        guard case .planChanged(let previousArrival) = trip.notice else {
            Issue.record("expected a plan change notice")
            return
        }
        #expect(previousArrival == t0 + 2400)
        #expect(trip.arrival == t0 + 3000)
        trip.dismissNotice()
        #expect(trip.notice == nil)
    }

    @Test func twoLinesAreOfferedSideBySideAndTheTripNeverFlipsBetweenThem() throws {
        var trip = try #require(ActiveTrip(template: template, itinerary: itinerary(train: 1500)))
        let request = try #require(trip.replanRequest(location: home.coordinate, now: t0))

        // Another line gets there sooner: both are offered, and the trip stays on the one it was showing.
        trip.apply([itinerary(train: 900, route: "B"), itinerary(train: 1500)], for: request)
        #expect(trip.branches.map(\.id) == ["B", "A"])
        #expect(trip.arrival == t0 + 3000)
        #expect(trip.notice == nil)
        #expect(trip.glance(at: t0).decision?.options.map(\.arrival) == [t0 + 2400, t0 + 3000])

        // Two runs of one line are one branch: the sooner of them.
        trip.apply([itinerary(train: 900, route: "B"), itinerary(train: 1200, route: "B"), itinerary(train: 1500)], for: request)
        #expect(trip.branches.map(\.ride.board) == [t0 + 900, t0 + 1500])

        // However the plans come back, the trip stays put and each line keeps its place.
        var slipping = itinerary(train: 900, route: "B")
        slipping.legs[2].option.arrival += 900
        trip.apply([itinerary(train: 1500), slipping], for: request)
        #expect(trip.branches.map(\.id) == ["B", "A"])
        #expect(trip.arrival == t0 + 3000)

        // The A being shown is missed: its branch moves on to the next A, and the trip stays on that line.
        trip.apply([itinerary(train: 900, route: "B"), itinerary(train: 2100)], for: request)
        #expect(trip.branches.map(\.ride.board) == [t0 + 900, t0 + 2100])
        #expect(trip.arrival == t0 + 3600)
        #expect(trip.notice == nil)
    }

    @Test func onceAWayIsPickedAnotherOnlyComesIntoItBySavingRealTime() throws {
        var trip = try #require(ActiveTrip(template: template, itinerary: itinerary(train: 1500)))
        let request = try #require(trip.replanRequest(location: home.coordinate, now: t0))
        trip.apply([itinerary(train: 1380, route: "B"), itinerary(train: 1500)], for: request)
        trip.choose(branch: "A", now: t0)
        #expect(trip.branches.isEmpty)
        #expect(trip.glance(at: t0).decision == nil)
        #expect(trip.arrival == t0 + 3000)

        // Two minutes sooner isn't worth an interruption.
        trip.apply([itinerary(train: 1380, route: "B"), itinerary(train: 1500)], for: request)
        #expect(trip.notice == nil)
        #expect(trip.branches.isEmpty)

        // Ten minutes sooner is worth asking about, and no more than asking.
        trip.apply([itinerary(train: 900, route: "B"), itinerary(train: 1500)], for: request)
        guard case .fasterOption(let faster) = trip.notice else {
            Issue.record("expected a faster option")
            return
        }
        #expect(faster.arrival == t0 + 2400)
        #expect(trip.arrival == t0 + 3000)

        // More than twenty, and the trip moves to it and says so.
        trip.apply([itinerary(train: 240, route: "B"), itinerary(train: 1500)], for: request)
        #expect(trip.notice == .switchedToFaster(previousArrival: t0 + 3000))
        #expect(trip.arrival == t0 + 1740)

        // That B has gone: the next B is the rider's, without their picking again.
        trip.apply([itinerary(train: 1800), itinerary(train: 2100, route: "B")], for: request)
        #expect(trip.branches.isEmpty)
        #expect(trip.arrival == t0 + 3600)
        #expect(trip.notice == .planChanged(previousArrival: t0 + 1740))

        // The line they are on no longer gets there at all: it is theirs to pick again.
        trip.apply([itinerary(train: 2100), itinerary(train: 2700, route: "C")], for: request)
        #expect(trip.branches.map(\.id) == ["A", "C"])
    }

    @Test func takingTheFasterOptionOffered() throws {
        var trip = try #require(ActiveTrip(template: template, itinerary: itinerary(train: 1500)))
        let request = try #require(trip.replanRequest(location: home.coordinate, now: t0))
        // The same train to board either way, so nothing to pick between there: a faster walk beyond it is offered.
        var shortcut = itinerary(train: 1500)
        shortcut.legs[2].option.mode = .drive
        shortcut.legs[2].option.arrival -= 700
        trip.apply([shortcut, itinerary(train: 1500)], for: request)
        #expect(trip.branches.isEmpty)
        guard case .fasterOption(let faster) = trip.notice else {
            Issue.record("expected a faster option")
            return
        }
        trip.follow(faster)
        #expect(trip.notice == nil)
        #expect(trip.arrival == t0 + 2300)
    }

    @Test func aMissedTrainReplansFromTheStationAndPartialPlansSliceIn() throws {
        var trip = try #require(ActiveTrip(template: template, itinerary: itinerary()))
        trip.update(location: stationA.coordinate, now: t0 + 880)
        trip.update(location: nil, now: t0 + 960)
        #expect(trip.hasBoarded)

        trip.markMissed()
        trip.update(location: nil, now: t0 + 970)
        #expect(!trip.hasBoarded)
        let request = try #require(trip.replanRequest(location: nil, now: t0 + 970))
        #expect(request.firstSegment == 1)

        trip.apply([itinerary(train: 1500, from: 1)], for: request)
        #expect(trip.legs.map(\.segmentIndex) == [0, 1, 2])
        #expect(trip.legs[0].mode == .drive)
        #expect(trip.legs[1].option.rides.first?.board == t0 + 1500)
        guard case .planChanged = trip.notice else {
            Issue.record("expected a plan change notice")
            return
        }
    }

    @Test func ignoresPlansThatArriveAfterTheRiderMovedOnAndFinishesAtTheEnd() throws {
        var trip = try #require(ActiveTrip(template: template, itinerary: itinerary()))
        let stale = try #require(trip.replanRequest(location: home.coordinate, now: t0))
        trip.update(location: stationA.coordinate, now: t0 + 850)
        trip.apply([itinerary(train: 1500)], for: stale)
        #expect(trip.legs[1].option.rides.first?.board == t0 + 900)

        trip.markArrived()
        trip.markArrived()
        #expect(trip.isFinished)
        #expect(trip.currentLeg == nil)
        #expect(trip.replanRequest(location: nil, now: t0) == nil)
        trip.markArrived()
        #expect(trip.currentSegment == 3)
    }
}

/// A transit leg that changes trains at Junction: `A` in, `B` out, with `delay` on the first one.
private func changingItinerary(delay: TimeInterval = 0, isRealtime: Bool = true, from firstSegment: Int = 0) -> Itinerary {
    let junction = StationRef(feedID: "f", stopID: "J", name: "Junction", coordinate: Coordinate(latitude: 40.73, longitude: -74.02))
    var first = ride("A", board: 900, alight: 1500, delay: delay)
    first.isRealtime = isRealtime
    first.alightStopName = "Junction"
    var second = Ride(routeName: "B", boardStopName: "Junction", alightStopName: "Station B",
                      scheduledBoard: t0 + 1740, board: t0 + 1740, alight: t0 + 2400, isRealtime: isRealtime,
                      stops: [RideStop(station: junction, time: t0 + 1740)], walkBefore: 120)
    second.isRealtime = isRealtime
    let all = [
        Leg(segmentIndex: 0, from: home, to: stationA, option: LegOption(mode: .drive, departure: t0, arrival: t0 + 600)),
        Leg(segmentIndex: 1, from: stationA, to: stationB,
            option: LegOption(mode: .transit, departure: t0 + 900 + delay, arrival: t0 + 2400, rides: [first, second])),
        Leg(segmentIndex: 2, from: stationB, to: office, option: LegOption(mode: .walk, departure: t0 + 2400, arrival: t0 + 2700)),
    ]
    return Itinerary(legs: all[firstSegment...].enumerated().map { offset, leg in
        var leg = leg
        leg.segmentIndex = offset
        return leg
    })
}

@Suite struct ActiveTripLearningTests {
    /// Drive due in at t0+600 for a train at t0+900: five minutes of planned buffer.
    private func trip() throws -> ActiveTrip {
        try #require(ActiveTrip(template: template, itinerary: itinerary(driveStart: 0)))
    }

    @Test func recordsWhatWasReallyInHandOnReachingTheStation() throws {
        var trip = try trip()
        trip.update(location: stationA.coordinate, now: t0 + 780) // three minutes later than planned
        let record = try #require(trip.drainRecords().first)
        #expect(record.approach == .drive)
        #expect(record.stationName == "Station A")
        #expect(record.routeName == "A")
        #expect(record.isObserved)
        #expect(!record.wasMissed)
        #expect(record.plannedBuffer == 300)
        #expect(record.timeInHand == 120)
        #expect(record.bufferUsed == 180)
        #expect(trip.drainRecords().isEmpty) // handed over once
    }

    @Test func aTrainRunningLateCountsAsTimeInHand() throws {
        var trip = try trip()
        let request = try #require(trip.replanRequest(location: home.coordinate, now: t0 + 100))
        trip.apply([itinerary(delay: 300, driveStart: 0)], for: request) // same train, five minutes down
        trip.update(location: stationA.coordinate, now: t0 + 780)

        let record = try #require(trip.drainRecords().first)
        #expect(record.plannedDeparture == t0 + 900)
        #expect(record.actualDeparture == t0 + 1200)
        #expect(record.timeInHand == 420)
        #expect(record.bufferUsed == -120) // needed less buffer than the plan set aside
    }

    @Test func arrivingAfterTheTrainHasGoneIsRecordedAsAMiss() throws {
        var trip = try trip()
        trip.update(location: stationA.coordinate, now: t0 + 1000)
        let record = try #require(trip.drainRecords().first)
        #expect(record.wasMissed)
        #expect(record.timeInHand == -100)
    }

    @Test func sayingTheTrainWasMissedCorrectsTheConnectionRatherThanCountingItTwice() throws {
        var trip = try trip()
        trip.update(location: stationA.coordinate, now: t0 + 700)
        trip.update(location: nil, now: t0 + 960) // the clock assumes boarding
        #expect(trip.hasBoarded)

        trip.markMissed(now: t0 + 960)
        let records = trip.drainRecords()
        #expect(records.count == 1)
        let record = try #require(records.first)
        #expect(record.wasMissed)
        #expect(record.timeInHand == 0)
        #expect(record.bufferUsed == 300) // the whole planned buffer went, and it still wasn't enough
    }

    @Test func recordsAChangeOfTrainsFromWhatRealtimeMadeOfIt() throws {
        var trip = try #require(ActiveTrip(template: template, itinerary: changingItinerary()))
        trip.update(location: stationA.coordinate, now: t0 + 600)
        _ = trip.drainRecords()

        // Riding: the first train comes in four minutes down, which eats the change at Junction.
        let request = try #require(trip.replanRequest(location: stationA.coordinate, now: t0 + 700))
        trip.apply([changingItinerary(delay: 240, from: 1)], for: request)
        trip.update(location: nil, now: t0 + 1200)
        trip.update(location: stationB.coordinate, now: t0 + 2400)

        let change = try #require(trip.drainRecords().first { $0.approach == .change })
        #expect(change.stationName == "Junction")
        #expect(change.routeName == "B")
        #expect(!change.isObserved)
        #expect(change.plannedBuffer == 120)  // alight 1500, two minutes across, board 1740
        #expect(change.timeInHand == -120)    // four minutes down turns two minutes in hand into a miss
        #expect(change.wasMissed)
    }

    @Test func leavesTheScheduleAloneWhenNothingLiveIsKnownAboutTheChange() throws {
        var trip = try #require(ActiveTrip(template: template, itinerary: changingItinerary(isRealtime: false)))
        trip.update(location: stationA.coordinate, now: t0 + 600)
        trip.update(location: stationB.coordinate, now: t0 + 2400)
        #expect(trip.drainRecords().allSatisfy { $0.approach != .change })
    }

    @Test func tracksTheArriveByTargetAndSettlesOnArrival() throws {
        var trip = try #require(ActiveTrip(template: template, itinerary: itinerary(driveStart: 0), arriveBy: t0 + 2500))
        let progress = try #require(trip.arriveByProgress(now: t0))
        #expect(progress.projectedArrival == t0 + 2400) // the plan gets there a hundred seconds early
        #expect(progress.standing == .onTime)
        #expect(!progress.isFinal)

        trip.markArrived(now: t0 + 700)
        trip.markArrived(now: t0 + 2200)
        trip.markArrived(now: t0 + 3300)
        #expect(trip.isFinished)
        let settled = try #require(trip.arriveByProgress(now: t0 + 9000))
        #expect(settled.isFinal)
        #expect(settled.projectedArrival == t0 + 3300)
        #expect(settled.standing == .late) // thirteen minutes past the target
    }

    /// A trip that starts with a ride: the walk to the platform is inside the leg, so there is no leg
    /// boundary to time it from — only the rider turning up at the stop.
    @Test func timesTheFirstBoardingFromTurningUpOnThePlatform() throws {
        let walkThenRide = Itinerary(legs: [
            Leg(segmentIndex: 0, from: home, to: stationB,
                option: LegOption(mode: .transit, departure: t0 + 300, arrival: t0 + 2_100,
                                  rides: [Ride(routeName: "A", boardStopName: "Station A", alightStopName: "Station B",
                                               scheduledBoard: t0 + 900, board: t0 + 900, alight: t0 + 2_100,
                                               stops: [RideStop(station: StationRef(feedID: "f", stopID: "A", name: "Station A", coordinate: stationA.coordinate), time: t0 + 900)],
                                               walkBefore: 420)]))
        ])
        let straight = TripTemplate(waypoints: [home, stationB], modes: [.transit])
        var trip = try #require(ActiveTrip(template: straight, itinerary: walkThenRide))

        // Due on the platform at t0 + 720; there at t0 + 800, and the train goes at t0 + 900.
        trip.update(location: home.coordinate, now: t0 + 300)
        trip.update(location: stationA.coordinate, now: t0 + 800)
        #expect(trip.drainRecords().isEmpty) // nothing to say until the train is caught
        // Seen still standing on the platform, the rider isn't on anything, whatever the timetable says left.
        trip.update(location: stationA.coordinate, now: t0 + 940)
        #expect(!trip.hasBoarded)
        // Gone from view (underground, or pulling away): on it.
        trip.update(location: nil, now: t0 + 945)
        #expect(trip.hasBoarded)

        let record = try #require(trip.drainRecords().first)
        #expect(record.approach == .walk)
        #expect(record.stationName == "Station A")
        #expect(record.plannedBuffer == 180)
        #expect(record.timeInHand == 100)
        #expect(!record.wasMissed)
    }

    /// Setting off from the platform itself teaches nothing about getting to it.
    @Test func learnsNothingFromATripStartedOnThePlatform() throws {
        let walkThenRide = Itinerary(legs: [
            Leg(segmentIndex: 0, from: home, to: stationB,
                option: LegOption(mode: .transit, departure: t0 + 300, arrival: t0 + 2_100,
                                  rides: [Ride(routeName: "A", boardStopName: "Station A", alightStopName: "Station B",
                                               scheduledBoard: t0 + 900, board: t0 + 900, alight: t0 + 2_100,
                                               stops: [RideStop(station: StationRef(feedID: "f", stopID: "A", name: "Station A", coordinate: stationA.coordinate), time: t0 + 900)],
                                               walkBefore: 420)]))
        ])
        var trip = try #require(ActiveTrip(template: TripTemplate(waypoints: [home, stationB], modes: [.transit]), itinerary: walkThenRide))
        trip.update(location: stationA.coordinate, now: t0)      // already there when Go was tapped
        trip.update(location: nil, now: t0 + 940)
        #expect(trip.hasBoarded)
        #expect(trip.drainRecords().isEmpty)
    }

    /// Walking to the station faster than the plan allowed for must not keep pushing the train back.
    @Test func replansFromThePlatformOnceTheRiderIsStandingOnIt() throws {
        let station = StationRef(feedID: "f", stopID: "A", name: "Station A", coordinate: stationA.coordinate)
        let walkThenRide = Itinerary(legs: [
            Leg(segmentIndex: 0, from: home, to: stationB,
                option: LegOption(mode: .transit, departure: t0 + 300, arrival: t0 + 2_100,
                                  rides: [Ride(routeName: "A", boardStopName: "Station A", alightStopName: "Station B",
                                               scheduledBoard: t0 + 900, board: t0 + 900, alight: t0 + 2_100,
                                               stops: [RideStop(station: station, time: t0 + 900)], walkBefore: 420)]))
        ])
        var trip = try #require(ActiveTrip(template: TripTemplate(waypoints: [home, stationB], modes: [.transit]), itinerary: walkThenRide))

        // Still at home, where the trip starts: a doorstep is not a platform, so the time in hand for
        // getting into the station still has to be allowed for.
        let atHome = try #require(trip.replanRequest(location: home.coordinate, now: t0))
        #expect(!atHome.isWaitingAtOrigin)

        // Still on the way: the plan has to keep allowing for the rest of the walk.
        let partWay = Coordinate(latitude: 40.71, longitude: -74.075)
        let onTheWay = try #require(trip.replanRequest(location: partWay, now: t0 + 60))
        #expect(!onTheWay.isWaitingAtOrigin)
        #expect(onTheWay.template.waypoints.first?.name == "Home")

        // There early: plan from the platform, or the walk gets allowed for twice over.
        trip.update(location: stationA.coordinate, now: t0 + 400)
        let waiting = try #require(trip.replanRequest(location: stationA.coordinate, now: t0 + 400))
        #expect(waiting.isWaitingAtOrigin)
        #expect(waiting.template.waypoints.first?.kind == .stop(feedID: "f", stopID: "A"))
        #expect(waiting.template.waypoints.map(\.name) == ["Station A", "Station B"])
    }

    @Test func doesNotCountThePlatformTwiceWhenTheLegBoundaryAlreadyTimedIt() throws {
        var trip = try trip()
        trip.update(location: stationA.coordinate, now: t0 + 780)
        trip.update(location: stationA.coordinate, now: t0 + 940) // boards, still standing at the same stop
        #expect(trip.hasBoarded)
        #expect(trip.drainRecords().count == 1)
    }

    @Test func withoutATargetThereIsNothingToReport() throws {
        let trip = try trip()
        #expect(trip.arriveByProgress(now: t0) == nil)
    }

    @Test func holdsATripWithoutATargetToTheArrivalItFirstPlanned() throws {
        var trip = try trip()
        let planned = trip.arrival
        trip.holdToPlannedArrival()
        #expect(trip.arriveBy == planned)
        #expect(trip.statedArriveBy == nil) // the plan's time, not one the rider gave
        #expect(trip.arriveByProgress(now: t0)?.standing == .onTime)

        // Survives being written down and read back as the plan's time.
        let restored = try JSONDecoder().decode(ActiveTrip.self, from: JSONEncoder().encode(trip))
        #expect(restored.arriveBy == planned)
        #expect(restored.statedArriveBy == nil)

        // Once the rider sets a time themselves, it is theirs.
        trip.arriveBy = planned + 600
        #expect(trip.statedArriveBy == planned + 600)
    }

    @Test func leavesATargetTheRiderGaveAlone() throws {
        var trip = try #require(ActiveTrip(template: template, itinerary: itinerary(driveStart: 0), arriveBy: t0 + 2500))
        trip.holdToPlannedArrival()
        #expect(trip.arriveBy == t0 + 2500)
        #expect(trip.statedArriveBy == t0 + 2500)
    }
}

extension ActiveTrip.Notice: Equatable {
    public static func == (lhs: Self, rhs: Self) -> Bool {
        switch (lhs, rhs) {
        case (.planChanged(let a), .planChanged(let b)): a == b
        case (.fasterOption(let a), .fasterOption(let b)): a.id == b.id
        case (.switchedToFaster(let a), .switchedToFaster(let b)): a == b
        default: false
        }
    }
}

extension ActiveTrip.ReplanRequest: Equatable {
    public static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.template == rhs.template && lhs.departure == rhs.departure && lhs.firstSegment == rhs.firstSegment
    }
}

@Suite struct TapToBoardTests {
    private func choices(_ boards: [TimeInterval], route: String = "A") -> [BoardingChoice] {
        boards.map { BoardingChoice(ride: ride(route, board: $0, alight: $0 + 1200), segment: 1, rideIndex: 0, leavesPlan: false) }
    }

    @Test func theNextThreeVehiclesAreListedOnTheWayToTheStation() throws {
        var trip = try #require(ActiveTrip(template: template, itinerary: itinerary()))
        trip.update(location: Coordinate(latitude: 40.71, longitude: -74.08), now: t0 + 400)
        let slot = try #require(trip.nextBoarding(at: t0 + 400))
        #expect(slot.segment == 1)
        #expect(!slot.isAboard)
        // The one that leaves before the drive gets there isn't one of them; nor is a fourth.
        let glance = try #require(trip.boardingGlance(choices([600, 900, 1200, 1500, 1800]), for: slot, at: t0 + 400))
        #expect(glance.options.map(\.departs) == [t0 + 900, t0 + 1200, t0 + 1500])
        #expect(glance.station == "Station A")
    }

    @Test func aVehicleTappedAheadOfTimeIsHeldAndBoardedWhenItLeaves() throws {
        var trip = try #require(ActiveTrip(template: template, itinerary: itinerary()))
        trip.update(location: Coordinate(latitude: 40.71, longitude: -74.08), now: t0 + 400)
        let all = choices([900, 1200, 1500])
        trip.pick(all[2], now: t0 + 400)
        #expect(trip.picked?.id == all[2].id)
        #expect(!trip.hasBoarded)
        let slot = try #require(trip.nextBoarding(at: t0 + 400))
        #expect(trip.boardingGlance(all, for: slot, at: t0 + 400)?.options.map(\.isPicked) == [false, false, true])

        // The planned one's time passing doesn't put the rider on it: they said which they're taking.
        trip.update(location: stationA.coordinate, now: t0 + 950)
        trip.update(location: nil, now: t0 + 1510)
        #expect(trip.hasBoarded)
        #expect(trip.boardedBy == .rider)
        #expect(trip.currentRide(at: t0 + 1510)?.board == t0 + 1500)
        #expect(trip.picked == nil)
        // Settled, and nothing to change to: no more buttons.
        #expect(trip.nextBoarding(at: t0 + 1510) == nil)
    }

    @Test func tappingTheOneLeavingNowBoardsItAtOnceAndTappingAHeldOneAgainLetsGo() throws {
        var trip = try #require(ActiveTrip(template: template, itinerary: itinerary()))
        trip.update(location: stationA.coordinate, now: t0 + 800)
        let all = choices([900, 1200, 1500])
        trip.pick(all[1], now: t0 + 800)
        trip.pick(all[1], now: t0 + 810)
        #expect(trip.picked == nil)
        trip.pick(all[0], now: t0 + 850)
        #expect(trip.hasBoarded)
        #expect(trip.boardedBy == .rider)
        #expect(trip.currentRide(at: t0 + 850)?.board == t0 + 900)
    }

    @Test func putAboardByTheClockTheRiderCanStillSayWhichOne() throws {
        var trip = try #require(ActiveTrip(template: template, itinerary: itinerary()))
        trip.update(location: stationA.coordinate, now: t0 + 800)
        trip.update(location: nil, now: t0 + 940)
        #expect(trip.boardedBy == .schedule)
        let slot = try #require(trip.nextBoarding(at: t0 + 1250))
        #expect(slot.isAboard)
        // The one just gone is still listed: it may be the one they're on.
        let all = choices([900, 1200, 1500])
        #expect(trip.boardingGlance(all, for: slot, at: t0 + 1250)?.options.count == 3)
        trip.pick(all[1], now: t0 + 1250)
        #expect(trip.boardedBy == .rider)
        #expect(trip.currentRide(at: t0 + 1250)?.board == t0 + 1200)
    }
}

private extension Coordinate {
    func offset(northMeters: Double) -> Coordinate {
        Coordinate(latitude: latitude + northMeters / 111_320, longitude: longitude)
    }
}
