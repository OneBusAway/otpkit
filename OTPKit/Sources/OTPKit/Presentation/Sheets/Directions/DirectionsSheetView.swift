//
//  DirectionsSheetView.swift
//  OTPKit
//
//  Created by Hilmy Veradin on 08/08/24.
//

import SwiftUI
import MapKit

/// The in-trip panel: a progress rail over the whole trip at the medium and
/// large detents, and a glanceable one-instruction bar at the tip detent.
///
/// At the expanded detents the anatomy is fixed: grabber → destination header →
/// scrolling rail → optional pinned footer. The header never scrolls and the
/// progress bar never resets — those two continuities make six trip moments
/// feel like one trip.
struct DirectionsSheetView: View {
    @EnvironmentObject private var tripPlannerVM: TripPlannerViewModel
    @EnvironmentObject private var mapCoordinator: MapCoordinator
    @Environment(\.otpTheme) private var theme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var showEndConfirmation = false

    let trip: Trip
    @Binding var sheetDetent: PresentationDetent

    /// The `focusedLeg` cursor: what the rider is looking at, as opposed to
    /// where they are. Nil means tethered to now. Shared across detents so
    /// expanding the sheet carries focus over.
    @State private var focusedLegIndex: Int?

    /// True once the rider tapped Start Trip. Before the first leg's start
    /// time the clock alone can't distinguish "reviewing the plan" from
    /// "guidance underway", so the button press is what flips the sheet from
    /// its overview footer to live guidance.
    @State private var tripStarted = false

    /// Start Trip and Hide collapse the sheet to the tip and vanish with the
    /// detent they leave, so VoiceOver's focus moves to the tip's instruction.
    @State private var focusTipInstruction = false

    /// The compact tip detent: the current instruction is one line, so the map
    /// keeps most of the screen. A custom detent so it can resolve taller at
    /// accessibility text sizes instead of clipping Dynamic Type.
    static let tipDetent: PresentationDetent = .custom(TipDetent.self)

    private static let tipHeight: CGFloat = 160
    private static let accessibilityTipHeight: CGFloat = 300

    private struct TipDetent: CustomPresentationDetent {
        static func height(in context: Context) -> CGFloat? {
            let height = context.dynamicTypeSize.isAccessibilitySize
                ? DirectionsSheetView.accessibilityTipHeight
                : DirectionsSheetView.tipHeight
            return min(height, context.maxDetentValue)
        }
    }

    public init(trip: Trip, sheetDetent: Binding<PresentationDetent>) {
        self.trip = trip
        _sheetDetent = sheetDetent
    }

    /// The trip with the latest times the server has for it. `trip` keeps its planned
    /// times: the sheet is presented by it, so it must not change while it is up.
    private var itinerary: Itinerary {
        tripPlannerVM.itineraryWithLiveTimes(trip.itinerary)
    }

    public var body: some View {
        TimelineView(.periodic(from: .now, by: 10)) { context in
            content(now: context.date)
        }
        .environment(\.laterDepartures, tripPlannerVM.laterDepartures)
        .presentationDragIndicator(.visible)
        .presentationDetents(
            [DirectionsSheetView.tipDetent, .medium, .large], selection: $sheetDetent
        )
        .interactiveDismissDisabled()
        .presentationBackgroundInteraction(.enabled(upThrough: .large))
        .confirmationDialog(
            OTPLoc("directions.end_trip_confirm_title", comment: "Title of the end-trip confirmation dialog"),
            isPresented: $showEndConfirmation,
            titleVisibility: .visible
        ) {
            Button(OTPLoc("directions.end_trip", comment: "Confirms ending the active trip"), role: .destructive) {
                Task { await tripPlannerVM.endTrip() }
            }
            Button(OTPLoc("directions.end_trip_cancel", comment: "Declines ending the active trip"), role: .cancel) {}
        } message: {
            Text(OTPLoc("directions.end_trip_confirm_message", comment: "Body of the end-trip confirmation dialog"))
        }
        .onChange(of: sheetDetent) { _, _ in
            updateMap(now: Date())
        }
        .onChange(of: focusedLegIndex) { _, _ in
            // The one place browsing drives the map: frame the focused leg,
            // or fall back to following the rider when focus clears.
            updateMap(now: Date())
        }
        .onAppear {
            // Pre-trip, open at the overview height so the rider sees the whole
            // plan and the Start Trip button; the tip detent hides both. Once
            // underway, reset to the tip instead of inheriting the previous
            // trip's expanded detent (End Trip only lives there).
            let progress = TripProgress(itinerary: itinerary, now: Date())
            sheetDetent = hasStarted(progress) ? Self.tipDetent : .medium
            updateMap(now: Date())
            tripPlannerVM.setLiveTimesOnScreen(true)
        }
        .onDisappear {
            tripPlannerVM.setLiveTimesOnScreen(false)
        }
    }

    @ViewBuilder
    private func content(now: Date) -> some View {
        let progress = TripProgress(itinerary: itinerary, now: now, vehicles: tripPlannerVM.liveVehicles)

        VStack(spacing: 0) {
            if sheetDetent == DirectionsSheetView.tipDetent {
                TipContentView(
                    trip: trip,
                    progress: progress,
                    focusedLegIndex: $focusedLegIndex,
                    focusInstruction: $focusTipInstruction
                )
            } else {
                // The rail between them scrolls, so on a short sheet it gives way
                // before the header or the buttons are squeezed. The header goes
                // first: at equal priority it got half the sheet and lost a line.
                TripHeaderView(trip: trip, progress: progress)
                    .layoutPriority(2)

                Divider()

                InTripRailView(
                    progress: progress,
                    focusedLegIndex: $focusedLegIndex
                )

                footer(progress)
                    .layoutPriority(1)
            }
        }
        .onChange(of: progress.phase) { _, _ in
            handlePhaseChange(progress)
        }
    }

    // MARK: - Footer

    /// Whether guidance is underway: either the rider tapped Start Trip, or
    /// the clock says the trip has already begun.
    private func hasStarted(_ progress: TripProgress) -> Bool {
        tripStarted || progress.phase != .notStarted
    }

    /// Start Trip is the only primary button in the whole flow; Hide and End
    /// Trip split the two intents the old close button conflated.
    @ViewBuilder
    private func footer(_ progress: TripProgress) -> some View {
        if !hasStarted(progress) {
            preTripFooter
        } else if sheetDetent != DirectionsSheetView.tipDetent {
            VStack(spacing: 0) {
                Divider()
                HStack(spacing: 12) {
                    Button {
                        focusTipInstruction = true
                        sheetDetent = DirectionsSheetView.tipDetent
                    } label: {
                        Text(OTPLoc("rail.hide", comment: "Collapses the trip sheet without ending the trip"))
                            .font(.body.weight(.semibold))
                            .frame(maxWidth: .infinity, minHeight: 48)
                            .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 12))
                            .foregroundStyle(.primary)
                    }

                    Button {
                        showEndConfirmation = true
                    } label: {
                        Text(OTPLoc("directions.end_trip", comment: "Confirms ending the active trip"))
                            .font(.body.weight(.semibold))
                            .frame(maxWidth: .infinity, minHeight: 48)
                            .background(
                                RoundedRectangle(cornerRadius: 12)
                                    .stroke(Color.red.opacity(0.35), lineWidth: 1)
                            )
                            .foregroundStyle(.red)
                    }
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 12)
            }
        }
    }

    private var preTripFooter: some View {
        VStack(spacing: 0) {
            Divider()
            Button {
                startTrip()
            } label: {
                Text(OTPLoc("rail.start_trip", comment: "Begins turn-by-turn guidance for the trip"))
                    .font(.body.weight(.semibold))
                    .frame(maxWidth: .infinity, minHeight: 50)
                    .background(theme.primaryColor, in: RoundedRectangle(cornerRadius: 12))
                    .foregroundStyle(.white)
            }
            .padding(.horizontal, 20)
            .padding(.top, 12)

            // A planned trip must be abandonable without starting it.
            Button {
                showEndConfirmation = true
            } label: {
                Text(OTPLoc("directions.end_trip", comment: "Confirms ending the active trip"))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.red)
                    .frame(maxWidth: .infinity, minHeight: 36)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 8)
        }
    }

    /// Begin guidance: collapse to the tip so the map does the wayfinding,
    /// frame the first step, and confirm with a haptic.
    private func startTrip() {
        tripStarted = true
        HapticManager.shared.success()
        focusTipInstruction = true
        sheetDetent = DirectionsSheetView.tipDetent
        updateMap(now: Date())
    }

    // MARK: - Map Coordination

    /// Approximate sheet height for map bottom padding at the current detent.
    private var currentSheetHeight: CGFloat {
        let screenHeight = UIScreen.main.bounds.height
        switch sheetDetent {
        case DirectionsSheetView.tipDetent:
            return dynamicTypeSize.isAccessibilitySize
                ? DirectionsSheetView.accessibilityTipHeight
                : DirectionsSheetView.tipHeight
        case .medium:
            return screenHeight * 0.5
        default:
            return screenHeight * 0.9
        }
    }

    /// What the map does at each detent: tip and medium frame the leg under the
    /// active cursor; large frames the whole itinerary and the rail is the interface.
    private func updateMap(now: Date) {
        if sheetDetent == .large {
            mapCoordinator.showItinerary(trip.itinerary)
            return
        }

        let progress = TripProgress(itinerary: itinerary, now: now)
        // Pre-trip the first leg is what matters; after arrival, the last —
        // panning back to the origin at the destination helps no one.
        let fallback = progress.phase == .arrived ? progress.legs.count - 1 : 0
        let legIndex = focusedLegIndex ?? progress.phase.legIndex ?? fallback
        guard progress.legs.indices.contains(legIndex) else { return }
        mapCoordinator.focusOnLeg(progress.legs[legIndex], bottomPadding: currentSheetHeight)
    }

    /// Re-tethers focus to live guidance once the trip phase catches up to the
    /// leg the rider was previewing, while leaving focus untouched if they are
    /// inspecting a different leg.
    static func resolvedFocusedLegIndex(_ focusedLegIndex: Int?, for progress: TripProgress) -> Int? {
        guard let focusedLegIndex else { return nil }
        let activeLegIndex: Int? = switch progress.phase {
        case .arrived:
            progress.legs.isEmpty ? nil : progress.legs.count - 1
        default:
            progress.phase.legIndex
        }
        return focusedLegIndex == activeLegIndex ? nil : focusedLegIndex
    }

    /// Auto-advance is announced, not silent: a rider staring at a stop sign
    /// isn't watching the screen.
    private func handlePhaseChange(_ progress: TripProgress) {
        guard progress.phase != .notStarted else { return }
        HapticManager.shared.success()

        let announcement = progress.localizedActivityName
            ?? OTPLoc("rail.arrived", comment: "The rider has reached the destination")
        AccessibilityNotification.Announcement(announcement).post()

        focusedLegIndex = Self.resolvedFocusedLegIndex(focusedLegIndex, for: progress)

        // Tethered focus follows the rider; untethered, the rail stays put.
        if focusedLegIndex == nil {
            updateMap(now: progress.now)
        }
    }
}

#Preview {
    @Previewable @State var sheetVisible = true
    @Previewable @State var directionSheetDetent = DirectionsSheetView.tipDetent
    let trip = Trip(origin: PreviewHelpers.createOrigin(), destination: PreviewHelpers.createDestination(), itinerary: PreviewHelpers.buildItin(legsCount: 2))

    Color(.systemGray5)
        .ignoresSafeArea()
        .sheet(isPresented: $sheetVisible) {
        DirectionsSheetView(
            trip: trip, sheetDetent: $directionSheetDetent
        )
        .environmentObject(PreviewHelpers.mockTripPlannerViewModel())
    }
}

#Preview {
    @Previewable @State var directionSheetDetent = DirectionsSheetView.tipDetent
    let trip = Trip(origin: PreviewHelpers.createOrigin(), destination: PreviewHelpers.createDestination(), itinerary: PreviewHelpers.buildItin(legsCount: 2))
    DirectionsSheetView(
        trip: trip, sheetDetent: $directionSheetDetent
    )
}
