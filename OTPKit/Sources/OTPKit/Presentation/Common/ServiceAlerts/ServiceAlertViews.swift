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

import SwiftUI

/// How a set of service alerts is marked. The icon differs as well as the colour,
/// so colour is never the only cue.
enum ServiceAlertStyle: Equatable {
    case info
    case warning
    case severe

    /// The mark for `alerts`, or nil when there are none: severe when any alert is
    /// severe, info when every one is info, and warning otherwise. That includes
    /// REST alerts, which carry no severity.
    static func style(for alerts: [ServiceAlert]) -> ServiceAlertStyle? {
        guard !alerts.isEmpty else { return nil }
        if alerts.contains(where: { $0.severity == .severe }) { return .severe }
        if alerts.allSatisfy({ $0.severity == .info }) { return .info }
        return .warning
    }

    var systemImage: String {
        switch self {
        case .info: "info.circle.fill"
        case .warning: "exclamationmark.triangle.fill"
        case .severe: "exclamationmark.octagon.fill"
        }
    }

    var color: Color {
        switch self {
        case .info: .blue
        case .warning: .orange
        case .severe: .red
        }
    }
}

/// The mark on a results row whose itinerary has service alerts.
struct ServiceAlertBadge: View {
    let style: ServiceAlertStyle

    var body: some View {
        Label {
            Text(OTPLoc("service_alerts.badge", comment: "Label for a service alert on a trip, such as a detour or a closed stop"))
        } icon: {
            Image(systemName: style.systemImage)
                .foregroundStyle(style.color)
        }
        .font(.subheadline.weight(.semibold))
    }
}

/// A leg's service alerts, shown under the leg: the most serious alert's title and
/// how many more there are. A tap opens every alert in full.
struct ServiceAlertsRow: View {
    /// Most serious first, so the title beside the mark is the alert the mark is for.
    let alerts: [ServiceAlert]

    /// Who shows the alerts when the row is tapped. Nil means the row's own sheet,
    /// which closes if the row goes away.
    let open: OpenServiceAlertsAction?

    @State private var isShowingAlerts = false

    init(alerts: [ServiceAlert], open: OpenServiceAlertsAction? = nil) {
        self.alerts = ServiceAlert.mostSeriousFirst(alerts)
        self.open = open
    }

    var body: some View {
        if let style = ServiceAlertStyle.style(for: alerts), let first = alerts.first {
            Button {
                if let open {
                    open(alerts)
                } else {
                    isShowingAlerts = true
                }
            } label: {
                Label {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(first.title)
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(3)
                            .multilineTextAlignment(.leading)
                        if let more = Self.moreText(count: alerts.count) {
                            Text(more)
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    }
                } icon: {
                    Image(systemName: style.systemImage)
                        .foregroundStyle(style.color)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(10)
                .background(style.color.opacity(0.12), in: RoundedRectangle(cornerRadius: 9))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .sheet(isPresented: $isShowingAlerts) {
                ServiceAlertsSheet(alerts: alerts)
            }
        }
    }

    /// "1 more alert" or "3 more alerts" after the first, or nil when there is only one.
    static func moreText(count: Int) -> String? {
        switch count {
        case ...1:
            nil
        case 2:
            OTPLoc("service_alerts.more_one", comment: "Shown under a service alert when the leg has one other alert")
        default:
            OTPLoc("service_alerts.more_fmt", comment: "Shown under a service alert: how many other alerts the leg has", count - 1)
        }
    }
}

/// Opens a leg's alerts in a sheet held by a view that stays on screen.
///
/// The progress rail sets it: its rows change as the trip moves on, so a sheet a row
/// held itself would close while the rider reads it, the moment the bus boards or the
/// ride ends. With this, only the rider closes it.
struct OpenServiceAlertsAction {
    private let handler: @MainActor ([ServiceAlert]) -> Void

    init(_ handler: @escaping @MainActor ([ServiceAlert]) -> Void) {
        self.handler = handler
    }

    @MainActor
    func callAsFunction(_ alerts: [ServiceAlert]) {
        handler(alerts)
    }
}

private struct OpenServiceAlertsKey: EnvironmentKey {
    static var defaultValue: OpenServiceAlertsAction? { nil }
}

extension EnvironmentValues {
    /// Set by the progress rail. Nil elsewhere, where each alerts row holds its own sheet.
    var openServiceAlerts: OpenServiceAlertsAction? {
        get { self[OpenServiceAlertsKey.self] }
        set { self[OpenServiceAlertsKey.self] = newValue }
    }
}

/// Alerts the rider opened, held until they close the sheet. Each opening is its own
/// sheet, even for the same leg.
struct OpenedServiceAlerts: Identifiable {
    let id = UUID()
    let alerts: [ServiceAlert]
}

/// Every alert on a leg in full, most serious first, each with a link to the
/// agency's page when it has one.
struct ServiceAlertsSheet: View {
    let alerts: [ServiceAlert]

    @Environment(\.dismiss) private var dismiss

    init(alerts: [ServiceAlert]) {
        self.alerts = ServiceAlert.mostSeriousFirst(alerts)
    }

    var body: some View {
        NavigationStack {
            List(Array(alerts.enumerated()), id: \.offset) { _, alert in
                ServiceAlertDetail(alert: alert)
            }
            .navigationTitle(OTPLoc("service_alerts.sheet_title", comment: "Title of the sheet that lists a leg's service alerts in full"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(OTPLoc("common.close", comment: "Close button"), systemImage: "xmark") {
                        dismiss()
                    }
                }
            }
        }
    }
}

/// One alert in full: its title, its text, and its link.
struct ServiceAlertDetail: View {
    let alert: ServiceAlert

    private var style: ServiceAlertStyle {
        ServiceAlertStyle.style(for: [alert]) ?? .warning
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label {
                Text(alert.title)
                    .font(.headline)
            } icon: {
                Image(systemName: style.systemImage)
                    .foregroundStyle(style.color)
            }

            // Without a header the title is the details' first line; skip a lone repeat.
            if let details = alert.details, details != alert.title {
                Text(details)
                    .font(.body)
            }

            if let url = alert.url {
                Link(OTPLoc("service_alerts.more_info", comment: "Opens the agency's web page about a service alert"), destination: url)
                    .font(.body.weight(.semibold))
            }
        }
        .textSelection(.enabled)
        .padding(.vertical, 4)
    }
}

#Preview {
    ServiceAlertsSheet(alerts: [
        ServiceAlert(
            header: "Route 13 is not serving stops north of W Mercer St",
            details: "Affected stops:\nStop #2690 1st Ave N & Mercer St (NB)",
            url: URL(string: "https://example.com/alerts/13"),
            severity: .severe
        ),
        ServiceAlert(header: "Summer timetables", details: "Some peak services run earlier than normal.", url: nil)
    ])
}
