import AppKit
import ServiceManagement
import SwiftUI
import SwoopbarCore
import SwoopbarUI

/// The settings window.
final class SettingsController: UsesServices {
    let services: Services
    private let thumb: InputSource, trackpad: InputSource
    private var window: NSWindow?
    private var model: SettingsModel?
    /// The mouse or the trackpad was switched on or off.
    var onInputs: () -> Void = {}

    init(_ services: Services, thumb: InputSource, trackpad: InputSource) { self.services = services; self.thumb = thumb; self.trackpad = trackpad }

    func open() {
        if window == nil {
            let m = makeModel()
            model = m
            window = AppWindow.make("\(AppInfo.name) Settings", SettingsView(model: m))
        }
        // The first-run window may have changed these meanwhile.
        model?.usesMouse = preferences.usesMouse
        model?.usesTrackpad = preferences.usesTrackpad
        model?.showsPictures = preferences.showsPictures
        model?.instantNeedsPermission = services.instantNeedsPermission
        model?.trackpadConflict = TrackpadSource.systemUsesThreeFingers
        model?.picturesNeedPermission = !WindowPictures.isAllowed
        if let window { AppWindow.show(window) }
    }

    private func makeModel() -> SettingsModel {
        let model = SettingsModel(tintStrength: preferences.tintStrength, sensitivity: preferences.sensitivity,
                                  launchAtLogin: SMAppService.mainApp.status == .enabled)
        model.usesMouse = preferences.usesMouse
        model.onMouse = { [weak self] on in
            guard let self else { return }
            self.preferences.usesMouse = on
            if on { self.thumb.start() } else { self.thumb.stop() }
            self.onInputs()
        }
        model.onSensitivity = { [weak self] in self?.preferences.sensitivity = $0 }
        model.usesTrackpad = preferences.usesTrackpad
        model.trackpadSensitivity = Double(preferences.trackpadSensitivity)
        model.onTrackpad = { [weak self, weak model] on in
            guard let self else { return }
            self.preferences.usesTrackpad = on
            if on { self.trackpad.start() } else { self.trackpad.stop() }
            model?.trackpadConflict = TrackpadSource.systemUsesThreeFingers
            self.onInputs()
        }
        model.onTrackpadSensitivity = { [weak self] in self?.preferences.trackpadSensitivity = $0 }
        model.instantJump = preferences.instantJump
        model.onInstant = { [weak self, weak model] on in
            self?.preferences.instantJump = on
            model?.instantNeedsPermission = self?.services.instantNeedsPermission ?? false
        }
        model.onTint = { [weak self] in self?.preferences.tintStrength = $0 }
        model.showsPictures = preferences.showsPictures
        model.onPictures = { [weak self, weak model] on in
            self?.services.showPictures(on)
            model?.picturesNeedPermission = !WindowPictures.isAllowed
        }
        model.onAskPictures = { WindowPictures.askPermission() }
        model.onLaunchAtLogin = { [weak model] on in
            guard let model else { return }
            do {
                if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
                model.loginMessage = SMAppService.mainApp.status == .requiresApproval ? "Allow it in System Settings > General > Login Items." : nil
            } catch { model.loginMessage = "macOS did not allow the change." }
            model.launchAtLogin = SMAppService.mainApp.status == .enabled
        }
        return model
    }
}

/// The first-run window. Nothing is asked for until its own button is clicked.
final class WelcomeController: NSObject, NSWindowDelegate, UsesServices {
    let services: Services
    private let thumb: InputSource, trackpad: InputSource
    private var window: NSWindow?
    private let model = WelcomeModel()
    private var timer: Timer?
    var onInputs: () -> Void = {}

    init(_ services: Services, thumb: InputSource, trackpad: InputSource) {
        self.services = services; self.thumb = thumb; self.trackpad = trackpad
        super.init()
        model.onMouse = { [weak self] in self?.preferences.usesMouse = true; self?.thumb.start(); self?.changed() }
        model.onTrackpad = { [weak self] in self?.preferences.usesTrackpad = true; self?.trackpad.start(); self?.changed() }
        model.onControl = { WindowRaiser.askPermission() }
        model.onPictures = { [weak self] in self?.services.showPictures(true); WindowPictures.askPermission(); self?.changed() }
        model.onDone = { [weak self] in self?.window?.close() }
    }
    func open() {
        if window == nil {
            window = AppWindow.make("Welcome to \(AppInfo.name)", WelcomeView(model: model))
            window?.delegate = self
        }
        refresh()
        timer?.invalidate()        // a permission may be given in System Settings meanwhile
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.refresh() }
        if let window { AppWindow.show(window) }
    }
    func windowWillClose(_ n: Notification) {
        timer?.invalidate(); timer = nil
        preferences.wasWelcomed = true
    }
    private func changed() { refresh(); onInputs() }
    private func refresh() {
        func set<T: Equatable>(_ key: ReferenceWritableKeyPath<WelcomeModel, T>, _ value: T) { if model[keyPath: key] != value { model[keyPath: key] = value } }
        set(\.mouseOn, preferences.usesMouse)
        set(\.trackpadOn, preferences.usesTrackpad)
        set(\.trackpadConflict, TrackpadSource.systemUsesThreeFingers)
        set(\.controlOn, WindowRaiser.isTrusted)
        set(\.picturesOn, preferences.showsPictures && WindowPictures.isAllowed)
    }
}
