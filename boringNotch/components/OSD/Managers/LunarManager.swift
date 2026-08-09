//
//  LunarManager.swift
//  boringNotch
//
//  Created by Alexander on 2026-02-07.
//

import AppKit
import CoreGraphics
import SwiftUI

@Observable
final class LunarManager {
    static let shared = LunarManager()
    
    private(set) var isLunarAvailable: Bool = false
    private(set) var isListening: Bool = false
    
    private var lastOSDHidden: Bool?
    private var eventListener: LunarEventListener?
    private var desiredListening = false
    private var listeningGeneration = 0
    private var listeningTask: Task<Void, Never>?
    
    private init() {
        refreshAvailability()
    }
    
    // MARK: - Availability
    
    func refreshAvailability() {
        Task.detached { [weak self] in
            let available = await XPCHelperClient.shared.isLunarAvailable()
            await MainActor.run {
                self?.isLunarAvailable = available
            }
        }
    }
    
    // MARK: - Listening
    
    func startListening() {
        guard !desiredListening else { return }
        desiredListening = true
        listeningGeneration += 1
        let generation = listeningGeneration

        let listener = eventListener ?? LunarEventListener(manager: self)
        eventListener = listener
        enqueueListeningTransition(listener: listener, generation: generation)
    }

    func stopListening() {
        guard desiredListening || (isListening && listeningTask == nil) else { return }
        desiredListening = false
        listeningGeneration += 1
        let generation = listeningGeneration
        enqueueListeningTransition(listener: nil, generation: generation)
    }

    private func enqueueListeningTransition(listener: LunarEventListener?, generation: Int) {
        let previousTask = listeningTask
        listeningTask = Task.detached { [weak self] in
            if let previousTask {
                await previousTask.value
            }
            guard let self else { return }

            let (shouldListen, currentGeneration) = await MainActor.run {
                (self.desiredListening, self.listeningGeneration)
            }
            guard generation == currentGeneration else { return }
            if shouldListen {
                guard let listener else { return }
                let started = await XPCHelperClient.shared.startLunarEventStream(listener: listener)
                await MainActor.run {
                    guard generation == self.listeningGeneration else { return }
                    self.isListening = started
                    self.isLunarAvailable = started
                    self.listeningTask = nil
                }
            } else {
                await XPCHelperClient.shared.stopLunarEventStream()
                await MainActor.run {
                    guard generation == self.listeningGeneration else { return }
                    self.isListening = false
                    self.listeningTask = nil
                }
            }
        }
    }
    
    func configureLunarOSD(hide: Bool) {
        guard hide != lastOSDHidden else { return }
        lastOSDHidden = hide
        Task { _ = await XPCHelperClient.shared.setLunarOSDHidden(hide) }
    }

    // Quit path: configureLunarOSD only fires and forgets, so restore explicitly and
    // let the caller await the helper's acknowledgement.
    @MainActor
    func restoreLunarOSDBeforeTermination() async {
        guard lastOSDHidden == true else { return }
        lastOSDHidden = false
        _ = await XPCHelperClient.shared.setLunarOSDHidden(false)
    }

    // MARK: - Brightness Handling
    
    private func handleBrightnessChange(display: Int, brightness: Double) {
        let targetScreenUUID = NSScreen.screens.first { screen in
            guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { return false }
            return CGDirectDisplayID(number.uint32Value) == CGDirectDisplayID(display)
        }?.displayUUID
        
        let isSubZero = brightness < 0
        let isXDR = brightness > 1.0

        let normalizedBrightness: Double = switch true {
            case isSubZero: max(0, 1 + brightness)
            case isXDR:     min(1, brightness - 1)
            default:        brightness
        }

        let iconString: String = switch true {
            case isSubZero: "moon.circle"
            case isXDR:     "sun.max.circle"
            default:        ""
        }

        let accentColor: Color? = switch true {
            case isSubZero: Color(red: 1,    green: 0.443, blue: 0.509)
            case isXDR:     Color(red: 0.58, green: 0.647, blue: 0.78)
            default:        nil
        }

        Task { @MainActor in
            BoringViewCoordinator.shared.toggleSneakPeek(
                status: true,
                type: .brightness,
                value: CGFloat(normalizedBrightness),
                icon: iconString,
                accent: accentColor,
                targetScreenUUID: targetScreenUUID
            )
        }
    }
    
    fileprivate func handleLunarEvent(_ event: BNLunarBrightnessEvent) {
        handleBrightnessChange(display: event.display, brightness: event.brightness)
    }

    fileprivate func handleLunarStreamStopped(reason: String?) {
        Task { @MainActor in
            self.isListening = false
            if reason != nil {
                self.isLunarAvailable = false
            }
        }
    }
}

@objc final class LunarEventListener: NSObject, BoringNotchXPCHelperLunarListener {
    weak var manager: LunarManager?

    init(manager: LunarManager) {
        self.manager = manager
        super.init()
    }

    func lunarEventDidUpdate(_ event: BNLunarBrightnessEvent) {
        manager?.handleLunarEvent(event)
    }

    func lunarStreamDidStop(_ reason: String?) {
        manager?.handleLunarStreamStopped(reason: reason)
    }
}
