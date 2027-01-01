//
//  UserDefaultsServices.swift
//  OTPKitDemo
//
//  Created by Hilmy Veradin on 25/06/24.
//

import Foundation
import OSLog

/// Manages data persistence
/// Each CRUD features divided by `MARK` comment
public final class UserDefaultsServices {
    public static let shared = UserDefaultsServices()
    private let userDefaults: UserDefaults
    private let savedLocationsKey = "SavedLocations"
    private let recentLocationsKey = "RecentLocations"

    init(userDefaults: UserDefaults = .standard) {
        self.userDefaults = userDefaults
    }

    // MARK: - Saved Location Data

    // Missing keys read as an empty list. Present values that are non-Data or fail to
    // decode return an error on read so callers can surface it, while write paths back
    // up the unreadable value once before recovering with an empty list.
    func getFavoriteLocationsData() -> Result<[Location], Error> {
        decodeStoredCollection([Location].self, forKey: savedLocationsKey, emptyValue: [])
    }

    func saveFavoriteLocationData(data: Location) -> Result<Void, Error> {
        var locations = loadCollectionForWrite(
            forKey: savedLocationsKey,
            emptyValue: [],
            read: getFavoriteLocationsData
        )

        // Check if location already exists (by title, subtitle, and coordinates to avoid duplicates)
        let locationExists = locations.contains { existingLocation in
            existingLocation.title == data.title &&
            existingLocation.subTitle == data.subTitle &&
            abs(existingLocation.latitude - data.latitude) < 0.0001 &&
            Self.longitudeDifference(existingLocation.longitude, data.longitude) < 0.0001
        }

        if locationExists {
            // Location already exists, no need to add again
            return .success(())
        }

        locations.append(data)
        return encodeAndSave(locations, forKey: savedLocationsKey)
    }

    func deleteFavoriteLocationData(with id: UUID) -> Result<Void, Error> {
        var locations = loadCollectionForWrite(
            forKey: savedLocationsKey,
            emptyValue: [],
            read: getFavoriteLocationsData
        )

        locations.removeAll { $0.id == id }
        return encodeAndSave(locations, forKey: savedLocationsKey)
    }

    // MARK: - Recent Location Data

    func getRecentLocations() -> Result<[Location], Error> {
        decodeStoredCollection(Set<Location>.self, forKey: recentLocationsKey, emptyValue: [])
            .map { $0.sorted { $0.date > $1.date } }
    }

    /// Loads recent locations and maps read failures to a logged user-facing message.
    func loadRecentLocationsState() -> (locations: [Location], errorMessage: String?) {
        switch getRecentLocations() {
        case .success(let locations):
            return (locations, nil)
        case .failure(let error):
            Logger.main.error("Failed to load recent locations: \(error.localizedDescription)")
            return ([], error.localizedDescription)
        }
    }

    func saveRecentLocations(data: Location) -> Result<Void, Error> {
        var locations = Set(
            loadCollectionForWrite(
                forKey: recentLocationsKey,
                emptyValue: [],
                read: getRecentLocations
            )
        )

        // Replace any equal Location without regressing its `date` to an older timestamp.
        var entry = data
        if let existingIndex = locations.firstIndex(of: data), locations[existingIndex].date > entry.date {
            entry.date = locations[existingIndex].date
        }
        locations.update(with: entry)
        return encodeAndSave(locations, forKey: recentLocationsKey)
    }

    // MARK: - Update Recent Location Date
    func updateRecentLocations(_ data: Location) -> Result<Void, Error> {
        var locations = Set(
            loadCollectionForWrite(
                forKey: recentLocationsKey,
                emptyValue: [],
                read: getRecentLocations
            )
        )

        if var existingLocation = locations.first(where: { $0.id == data.id }) {
            existingLocation.date = Date()
            locations.update(with: existingLocation)
        }

        return encodeAndSave(locations, forKey: recentLocationsKey)
    }

    // MARK: - Delete Recent Location
    func deleteRecentLocation(with id: UUID) -> Result<Void, Error> {
        var locations = Set(
            loadCollectionForWrite(
                forKey: recentLocationsKey,
                emptyValue: [],
                read: getRecentLocations
            )
        )

        if let index = locations.firstIndex(where: { $0.id == id }) {
            locations.remove(at: index)
        }

        return encodeAndSave(locations, forKey: recentLocationsKey)
    }

    // MARK: - Trip Options Data

    private let wheelchairAccessibleKey = "OTPKit.TripOptions.wheelchairAccessible"
    private let maxWalkingDistanceKey = "OTPKit.TripOptions.maxWalkingDistance"
    private let routePreferenceKey = "OTPKit.TripOptions.routePreference"

    /// Loads saved trip options from UserDefaults
    /// Returns nil if no saved options exist
    func loadTripOptions() -> TripOptions? {
        // Check if any key exists, if not, return nil (first launch)
        guard userDefaults.object(forKey: wheelchairAccessibleKey) != nil ||
              userDefaults.object(forKey: maxWalkingDistanceKey) != nil ||
              userDefaults.object(forKey: routePreferenceKey) != nil else {
            return nil
        }

        let wheelchairAccessible = userDefaults.bool(forKey: wheelchairAccessibleKey)

        let walkingDistanceRawValue = userDefaults.integer(forKey: maxWalkingDistanceKey)
        let walkingDistance = WalkingDistance(rawValue: walkingDistanceRawValue) ?? .oneMile

        let routePreferenceRawValue = userDefaults.string(forKey: routePreferenceKey) ?? RoutePreference.fastestTrip.rawValue
        let routePreference = RoutePreference(rawValue: routePreferenceRawValue) ?? .fastestTrip

        return TripOptions(
            isWheelchairAccessible: wheelchairAccessible,
            maxWalkingDistance: walkingDistance,
            routePreference: routePreference
        )
    }

    /// Saves trip options to UserDefaults
    func saveTripOptions(_ options: TripOptions) {
        userDefaults.set(options.isWheelchairAccessible, forKey: wheelchairAccessibleKey)
        userDefaults.set(options.maxWalkingDistance.rawValue, forKey: maxWalkingDistanceKey)
        userDefaults.set(options.routePreference.rawValue, forKey: routePreferenceKey)
    }

    // MARK: - User Defaults Utils

    func deleteAllObjects() {
        userDefaults.removeObject(forKey: savedLocationsKey)
        userDefaults.removeObject(forKey: unreadableBackupKey(for: savedLocationsKey))
        userDefaults.removeObject(forKey: recentLocationsKey)
        userDefaults.removeObject(forKey: unreadableBackupKey(for: recentLocationsKey))
        userDefaults.removeObject(forKey: wheelchairAccessibleKey)
        userDefaults.removeObject(forKey: maxWalkingDistanceKey)
        userDefaults.removeObject(forKey: routePreferenceKey)
    }
}

private extension UserDefaultsServices {
    static func longitudeDifference(_ lhs: Double, _ rhs: Double) -> Double {
        let raw = abs(lhs - rhs).truncatingRemainder(dividingBy: 360)
        return min(raw, 360 - raw)
    }

    func unreadableLocationsError(underlying: Error) -> Error {
        NSError(
            domain: "UserDefaults",
            code: 1001,
            userInfo: [
                NSLocalizedDescriptionKey: OTPLoc(
                    "error.saved_locations_unavailable",
                    comment: "Shown when stored locations can't be read"
                ),
                NSUnderlyingErrorKey: underlying
            ]
        )
    }

    func decodeStoredCollection<T: Decodable>(
        _ collectionType: T.Type,
        forKey key: String,
        emptyValue: T
    ) -> Result<T, Error> {
        guard let storedObject = userDefaults.object(forKey: key) else {
            return .success(emptyValue)
        }

        guard let data = storedObject as? Data else {
            let typeError = NSError(
                domain: "UserDefaults",
                code: 1002,
                userInfo: [
                    NSLocalizedDescriptionKey: "Expected Data for key '\(key)', found \(type(of: storedObject))"
                ]
            )
            return .failure(unreadableLocationsError(underlying: typeError))
        }

        do {
            return .success(try JSONDecoder().decode(collectionType, from: data))
        } catch {
            return .failure(unreadableLocationsError(underlying: error))
        }
    }

    func unreadableBackupKey(for key: String) -> String {
        "\(key).unreadable"
    }

    func loadCollectionForWrite<T>(
        forKey key: String,
        emptyValue: T,
        read: () -> Result<T, Error>
    ) -> T {
        switch read() {
        case let .success(existing):
            return existing
        case let .failure(error):
            let backupKey = unreadableBackupKey(for: key)
            let wroteBackup: Bool
            if userDefaults.object(forKey: backupKey) == nil,
               let unreadableValue = userDefaults.object(forKey: key) {
                userDefaults.set(unreadableValue, forKey: backupKey)
                wroteBackup = true
            } else {
                wroteBackup = false
            }

            let underlying = ((error as NSError).userInfo[NSUnderlyingErrorKey] as? Error) ?? error
            let detail = String(describing: underlying)
            if wroteBackup {
                Logger.main.error("Failed to read stored locations for '\(key)'; backed up unreadable data: \(detail)")
            } else {
                Logger.main.error("Failed to read stored locations for '\(key)'; keeping existing backup: \(detail)")
            }
            return emptyValue
        }
    }

    func encodeAndSave<T: Encodable>(_ value: T, forKey key: String) -> Result<Void, Error> {
        do {
            let encoded = try JSONEncoder().encode(value)
            userDefaults.set(encoded, forKey: key)
            return .success(())
        } catch {
            return .failure(error)
        }
    }
}

// MARK: - Trip Options Model

/// Represents the persisted trip planning options.
/// These options are saved to UserDefaults and restored on app launch.
/// Time/date preferences are intentionally not persisted.
public struct TripOptions: Sendable {
    /// Whether routes should be wheelchair accessible
    public let isWheelchairAccessible: Bool

    /// Maximum walking distance for trip segments
    public let maxWalkingDistance: WalkingDistance

    /// Route optimization preference (fastest vs fewest transfers)
    public let routePreference: RoutePreference

    public init(
        isWheelchairAccessible: Bool,
        maxWalkingDistance: WalkingDistance,
        routePreference: RoutePreference
    ) {
        self.isWheelchairAccessible = isWheelchairAccessible
        self.maxWalkingDistance = maxWalkingDistance
        self.routePreference = routePreference
    }
}
