//
//  TripPlannerViewModel+Notifications.swift
//  OTPKit
//
//  Copyright © Open Transit Software Foundation
//  This source code is licensed under the Apache 2.0 license found in the
//  LICENSE file in the root directory of this source tree.
//

import Foundation

// MARK: - Posting

extension TripPlannerViewModel {
    /// Posts `name` with the owning `TripPlanner` as its object, adding `itinerary` under
    /// `Notifications.itineraryKey` when there is one. A post with nothing to add carries
    /// no `userInfo`, as before.
    func post(_ name: Notification.Name, itinerary: Itinerary? = nil, userInfo: [String: Any] = [:]) {
        var userInfo = userInfo
        if let itinerary {
            userInfo[Notifications.itineraryKey] = itinerary
        }
        notificationCenter.post(name: name, object: owner, userInfo: userInfo.isEmpty ? nil : userInfo)
    }
}
