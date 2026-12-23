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

import Foundation
import OSLog
import UIKit

/// What `LiveTripTimes` reads from outside: the clock, how it waits, and where the
/// app's foreground and background notifications arrive. Tests replace them.
struct LiveTripTimesEnvironment {
    var now: () -> Date = { Date() }
    var sleep: (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
    var lifecycleCenter: NotificationCenter = .default
}

/// Keeps a started trip's times current. While a transit leg of the trip is still
/// ahead or underway, fetches the trip's legs from the server every 30 seconds and
/// hands each change to `onUpdate`. The same fetch places the vehicle on each ride,
/// handed to `onVehicles`.
///
/// Stops on its own once every ride is over, waits while the app is in the
/// background or the trip's directions are off screen (fetching at once when they
/// are back), waits longer after each failed
/// fetch, and fetches nothing until the first ride is an hour away: servers have no
/// predictions before then.
@MainActor
final class LiveTripTimes {
    /// How often an underway trip is fetched.
    static let interval: Duration = .seconds(30)

    /// The longest wait after failed fetches. The wait doubles with each failure.
    static let longestBackoff: Duration = .seconds(300)

    /// How far ahead a ride's predictions are worth fetching.
    static let lookahead: TimeInterval = 60 * 60

    /// How long after its expected end a ride is still fetched: a bus running late
    /// past its last prediction gets a later one.
    static let gracePeriod: TimeInterval = 2 * 60

    /// The trip with its latest times.
    private(set) var itinerary: Itinerary

    /// Where the vehicle on each of the trip's rides is, keyed by leg id. Only rides
    /// with a current position are in it.
    private(set) var vehicles: [String: LegVehicle] = [:]

    private let service: any LegTimesService
    private let environment: LiveTripTimesEnvironment
    private let onUpdate: (Itinerary) -> Void
    private let onVehicles: ([String: LegVehicle]) -> Void

    private var task: Task<Void, Never>?
    /// Takes the vehicles away once their positions are stale; see `scheduleRemoval(now:)`.
    private(set) var removalTask: Task<Void, Never>?
    private var lifecycleObservers: LifecycleObservers?
    /// Counts loops started, so a loop that ends after a newer one began leaves it alone.
    private var runCount = 0
    private var failures = 0
    private var isStarted = false
    private var isStopped = false
    private var isInBackground = false
    private var isOnScreen = true

    init(
        itinerary: Itinerary,
        service: any LegTimesService,
        environment: LiveTripTimesEnvironment = LiveTripTimesEnvironment(),
        onVehicles: @escaping ([String: LegVehicle]) -> Void = { _ in },
        onUpdate: @escaping (Itinerary) -> Void
    ) {
        self.itinerary = itinerary
        self.service = service
        self.environment = environment
        self.onVehicles = onVehicles
        self.onUpdate = onUpdate
    }

    /// True while fetches are scheduled.
    var isRunning: Bool {
        task != nil
    }

    /// The running fetch loop, so tests can wait for it to finish.
    var runningTask: Task<Void, Never>? {
        task
    }

    /// Starts fetching: at once, or an hour before the first ride. Does nothing for a
    /// trip with no leg the server can fetch: a REST plan, a server before OTP 2.7, or
    /// a trip with no transit.
    func start() {
        guard !isStopped, !isStarted,
              !Self.pendingLegIDs(in: itinerary, now: environment.now()).isEmpty else { return }
        isStarted = true
        observeLifecycle()
        updateRunning()
    }

    /// Whether the trip's directions are on screen. A host can keep the planner, and so
    /// this, alive under other screens; nobody sees the times there, so fetching waits
    /// as it does in the background, and fetches at once when they are back.
    func setOnScreen(_ onScreen: Bool) {
        isOnScreen = onScreen
        updateRunning()
    }

    /// Stops for good: the trip ended or was replaced. A fetch already on its way is
    /// dropped when it comes back.
    func stop() {
        isStopped = true
        task?.cancel()
        task = nil
        removalTask?.cancel()
        removalTask = nil
        lifecycleObservers = nil
    }

    // MARK: - Fetching

    private func run() {
        task?.cancel()
        runCount += 1
        let run = runCount
        let sleep = environment.sleep
        // Weak, and held only while fetching: a trip dropped without `stop()` must not
        // be kept alive through a long wait.
        task = Task { [weak self] in
            while !Task.isCancelled {
                guard let delay = await self?.refresh() else { break }
                do {
                    try await sleep(delay)
                } catch {
                    break
                }
            }
            if let self, self.runCount == run {
                self.task = nil
            }
        }
    }

    /// Fetches the trip's legs once and applies their times. Returns how long to wait
    /// before the next fetch, or nil when there is nothing left to fetch.
    func refresh() async -> Duration? {
        let now = environment.now()
        let ids = Self.pendingLegIDs(in: itinerary, now: now)
        guard !ids.isEmpty else {
            // Every ride is over: the rider has left the last vehicle.
            setVehicles([:], now: now)
            return nil
        }
        if let wait = Self.waitForLookahead(itinerary: itinerary, now: now) {
            return wait
        }

        do {
            let times = try await service.fetchLegTimes(ids: ids)
            // Stopped, or sent to the background, while the request was out.
            guard !Task.isCancelled, !isStopped else { return nil }
            failures = 0
            let fetchedAt = environment.now()
            let updated = itinerary.updating(with: times, now: fetchedAt)
            if updated != itinerary {
                itinerary = updated
                onUpdate(updated)
            }
            setVehicles(times.compactMapValues { $0.vehicle?.stamped(at: fetchedAt) }, now: fetchedAt)
        } catch {
            guard !Task.isCancelled, !isStopped, !(error is CancellationError) else { return nil }
            failures += 1
            Logger.main.warning("Keeping the trip's last times, fetching its legs failed: \(error.localizedDescription)")
            // The last positions stay until they go stale, as the times do.
            setVehicles(vehicles, now: environment.now())
        }

        return Self.delay(afterFailures: failures)
    }

    /// Keeps the positions in `fetched` still current at `now`, and reports them if that
    /// changes what is shown.
    private func setVehicles(_ fetched: [String: LegVehicle], now: Date) {
        let current = fetched.filter { $0.value.isCurrent(at: now) }
        if current != vehicles {
            vehicles = current
            onVehicles(current)
        }
        scheduleRemoval(now: now)
    }

    /// Waits until the oldest position shown goes stale, then takes it away. Fetches
    /// can't be left to do that: after failures the next can be five minutes off, and
    /// none runs while the directions are off screen.
    private func scheduleRemoval(now: Date) {
        removalTask?.cancel()
        removalTask = nil
        guard !isStopped, let oldest = vehicles.values.compactMap(\.lastUpdated).min() else { return }

        // A second past the cutoff, which itself still counts as current.
        let wait = oldest.addingTimeInterval(LegVehicle.staleAfter + 1).timeIntervalSince(now)
        let sleep = environment.sleep
        removalTask = Task { [weak self] in
            do {
                try await sleep(.seconds(wait))
            } catch {
                return
            }
            guard !Task.isCancelled, let self else { return }
            self.setVehicles(self.vehicles, now: self.environment.now())
        }
    }

    /// The ids of the trip's rides that are still ahead, underway, or just over.
    static func pendingLegIDs(in itinerary: Itinerary, now: Date) -> [String] {
        pendingLegs(in: itinerary, now: now).compactMap(\.id)
    }

    private static func pendingLegs(in itinerary: Itinerary, now: Date) -> [Leg] {
        itinerary.legs.filter { $0.id != nil && $0.endTime.addingTimeInterval(gracePeriod) > now }
    }

    /// How long to wait before the next fetch: the interval, doubled for each failure
    /// in a row up to `longestBackoff`.
    static func delay(afterFailures failures: Int) -> Duration {
        guard failures > 0 else { return interval }
        return min(interval * (1 << min(failures, 10)), longestBackoff)
    }

    /// How long until the trip's next ride comes within `lookahead`, or nil once it has.
    static func waitForLookahead(itinerary: Itinerary, now: Date) -> Duration? {
        guard let nextStart = pendingLegs(in: itinerary, now: now).map(\.startTime).min() else { return nil }
        let untilLookahead = nextStart.timeIntervalSince(now) - lookahead
        return untilLookahead > 0 ? .seconds(Int(untilLookahead.rounded())) : nil
    }

    // MARK: - App Lifecycle

    /// In the background nobody sees the times, so fetching waits; coming back fetches
    /// at once, since the times on screen went stale meanwhile.
    private func observeLifecycle() {
        let center = environment.lifecycleCenter
        lifecycleObservers = LifecycleObservers(center: center, tokens: [
            center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.setInBackground(true) }
            },
            center.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.setInBackground(false) }
            }
        ])
    }

    private func setInBackground(_ inBackground: Bool) {
        isInBackground = inBackground
        updateRunning()
    }

    /// Fetches only while someone can see the times: the app in the foreground and the
    /// directions on screen. Starting again fetches at once.
    private func updateRunning() {
        guard isStarted, !isStopped else { return }
        if isInBackground || !isOnScreen {
            task?.cancel()
            task = nil
        } else if task == nil {
            run()
        }
    }
}

/// Notification observers that are removed when this is released.
private final class LifecycleObservers {
    private let center: NotificationCenter
    private let tokens: [NSObjectProtocol]

    init(center: NotificationCenter, tokens: [NSObjectProtocol]) {
        self.center = center
        self.tokens = tokens
    }

    deinit {
        for token in tokens {
            center.removeObserver(token)
        }
    }
}
