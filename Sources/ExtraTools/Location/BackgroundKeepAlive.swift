//
//  BackgroundKeepAlive.swift
//  Extra Tools — part of Unified Sideload Host
//
//  Copyright (C) 2026 the Unified Sideload Host contributors.
//  Licensed under the GNU Affero General Public License v3.0. See LICENSE.
//
//  Keeps iOS from suspending Extra Tools (and the built-in SideStore) during
//  pairing, Side by Side installs/refreshes and simulated location sessions.
//  Location updates run while a session is active, the idle timer stays off,
//  and a short timer refreshes the location request and background task every
//  7 seconds (inside the 5 to 10 second window).
//

import Combine
import CoreLocation
import Foundation
import UIKit

final class BackgroundKeepAlive: NSObject, ObservableObject, CLLocationManagerDelegate {
    static let shared = BackgroundKeepAlive()

    @Published private(set) var isActive = false
    @Published private(set) var status = "Off"

    private let locationManager = CLLocationManager()
    private var reasons: Set<String> = []
    private var timer: DispatchSourceTimer?
    private var backgroundTask = UIBackgroundTaskIdentifier.invalid

    private override init() {
        super.init()
        locationManager.delegate = self
        locationManager.desiredAccuracy = kCLLocationAccuracyThreeKilometers
        locationManager.distanceFilter = kCLDistanceFilterNone
        locationManager.pausesLocationUpdatesAutomatically = false
        locationManager.allowsBackgroundLocationUpdates = true
        locationManager.showsBackgroundLocationIndicator = true
        locationManager.activityType = .other
    }

    /// Starts keep-alive for `reason`. Safe to call more than once.
    func begin(_ reason: String) {
        reasons.insert(reason)
        if !isActive {
            start()
        }
    }

    /// Ends keep-alive for `reason`. Stops when no reason remains.
    func end(_ reason: String) {
        reasons.remove(reason)
        if reasons.isEmpty {
            stop()
        }
    }

    private func start() {
        guard !isActive else { return }
        isActive = true
        UIApplication.shared.isIdleTimerDisabled = true
        beginBackgroundTask()

        switch locationManager.authorizationStatus {
        case .notDetermined:
            status = "Waiting for location permission"
            locationManager.requestWhenInUseAuthorization()
        case .authorizedWhenInUse, .authorizedAlways:
            status = "Active (location every 7s)"
            locationManager.startUpdatingLocation()
        case .denied, .restricted:
            status = "Location permission denied"
        @unknown default:
            status = "Active"
        }

        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now() + 7, repeating: 7, leeway: .milliseconds(500))
        timer.setEventHandler { [weak self] in
            self?.tick()
        }
        timer.resume()
        self.timer = timer
    }

    private func stop() {
        guard isActive else { return }
        isActive = false
        status = "Off"
        timer?.cancel()
        timer = nil
        locationManager.stopUpdatingLocation()
        UIApplication.shared.isIdleTimerDisabled = false
        endBackgroundTask()
    }

    /// Anti-sleep tick: refresh the location request and renew the background
    /// task before iOS can suspend the app.
    private func tick() {
        guard isActive else { return }
        UIApplication.shared.isIdleTimerDisabled = true

        let status = locationManager.authorizationStatus
        if status == .authorizedWhenInUse || status == .authorizedAlways {
            // Restart the location request so iOS sees a fresh update request
            // every 7 seconds.
            locationManager.stopUpdatingLocation()
            locationManager.startUpdatingLocation()
            self.status = "Active (location every 7s)"
        }

        if backgroundTask != .invalid {
            UIApplication.shared.endBackgroundTask(backgroundTask)
            backgroundTask = .invalid
        }
        beginBackgroundTask()
    }

    private func beginBackgroundTask() {
        guard backgroundTask == .invalid else { return }
        backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "ExtraToolsKeepAlive") { [weak self] in
            DispatchQueue.main.async {
                guard let self else { return }
                if self.backgroundTask != .invalid {
                    UIApplication.shared.endBackgroundTask(self.backgroundTask)
                    self.backgroundTask = .invalid
                }
                if self.isActive {
                    self.beginBackgroundTask()
                }
            }
        }
    }

    private func endBackgroundTask() {
        guard backgroundTask != .invalid else { return }
        UIApplication.shared.endBackgroundTask(backgroundTask)
        backgroundTask = .invalid
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        DispatchQueue.main.async { [weak self] in
            guard let self, self.isActive else { return }
            switch manager.authorizationStatus {
            case .authorizedWhenInUse, .authorizedAlways:
                manager.startUpdatingLocation()
                self.status = "Active (location every 7s)"
            case .denied, .restricted:
                self.status = "Location permission denied"
            default:
                break
            }
        }
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        // Keep the timer and background task going even when no fix is ready.
    }
}
