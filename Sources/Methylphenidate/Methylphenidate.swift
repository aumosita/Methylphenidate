import AppKit
import IOKit.pwr_mgt
import ServiceManagement

enum SleepAssertionError: LocalizedError {
    case creationFailed(type: String, code: kern_return_t)

    var errorDescription: String? {
        switch self {
        case .creationFailed(let type, let code):
            return "Failed to create \(type) assertion (error code: \(code))."
        }
    }
}

enum KeepAwakeMode: String, CaseIterable {
    case systemAndDisplay
    case systemOnly

    var menuTitle: String {
        switch self {
        case .systemAndDisplay:
            return "Prevent System Sleep + Display Sleep"
        case .systemOnly:
            return "Prevent System Sleep Only"
        }
    }

    var usesDisplayAssertion: Bool {
        switch self {
        case .systemAndDisplay:
            return true
        case .systemOnly:
            return false
        }
    }
}

final class AppPreferences {
    private enum Keys {
        static let enableKeepAwakeOnLaunch = "enableKeepAwakeOnLaunch"
        static let preferredMode = "preferredMode"
    }

    private let defaults = UserDefaults.standard

    var enableKeepAwakeOnLaunch: Bool {
        get {
            if defaults.object(forKey: Keys.enableKeepAwakeOnLaunch) == nil {
                return true
            }

            return defaults.bool(forKey: Keys.enableKeepAwakeOnLaunch)
        }
        set {
            defaults.set(newValue, forKey: Keys.enableKeepAwakeOnLaunch)
        }
    }

    var preferredMode: KeepAwakeMode {
        get {
            guard
                let rawValue = defaults.string(forKey: Keys.preferredMode),
                let mode = KeepAwakeMode(rawValue: rawValue)
            else {
                return .systemAndDisplay
            }

            return mode
        }
        set {
            defaults.set(newValue.rawValue, forKey: Keys.preferredMode)
        }
    }
}

final class LaunchAtLoginController {
    enum LaunchAtLoginError: LocalizedError {
        case unavailableOutsideAppBundle
        case unsupportedStatus(String)

        var errorDescription: String? {
            switch self {
            case .unavailableOutsideAppBundle:
                return "Launch at Login is available only when running from a .app bundle."
            case .unsupportedStatus(let status):
                return "Launch at Login is unavailable (service status: \(status))."
            }
        }
    }

    var isAvailable: Bool {
        guard isRunningFromAppBundle else { return false }

        switch SMAppService.mainApp.status {
        case .enabled, .notRegistered, .requiresApproval:
            return true
        case .notFound:
            return false
        @unknown default:
            return false
        }
    }

    var isEnabled: Bool {
        SMAppService.mainApp.status == .enabled
    }

    func setEnabled(_ enabled: Bool) throws {
        guard isRunningFromAppBundle else {
            throw LaunchAtLoginError.unavailableOutsideAppBundle
        }

        if enabled {
            try SMAppService.mainApp.register()
        } else {
            try SMAppService.mainApp.unregister()
        }
    }

    private var isRunningFromAppBundle: Bool {
        Bundle.main.bundleURL.pathExtension.lowercased() == "app"
    }
}

final class SleepAssertionController {
    private var noIdleSleepAssertionID: IOPMAssertionID?
    private var noDisplaySleepAssertionID: IOPMAssertionID?

    private(set) var activeMode: KeepAwakeMode?
    var isActive: Bool { activeMode != nil }

    func activate(mode: KeepAwakeMode) throws {
        deactivate()

        let reason = "Methylphenidate is keeping your Mac awake." as CFString

        var idleAssertionID: IOPMAssertionID = 0
        let idleResult = IOPMAssertionCreateWithName(
            kIOPMAssertionTypeNoIdleSleep as CFString,
            IOPMAssertionLevel(kIOPMAssertionLevelOn),
            reason,
            &idleAssertionID
        )

        guard idleResult == kIOReturnSuccess else {
            throw SleepAssertionError.creationFailed(type: "NoIdleSleep", code: idleResult)
        }

        var displayAssertionID: IOPMAssertionID?
        if mode.usesDisplayAssertion {
            var createdDisplayAssertionID: IOPMAssertionID = 0
            let displayResult = IOPMAssertionCreateWithName(
                kIOPMAssertionTypeNoDisplaySleep as CFString,
                IOPMAssertionLevel(kIOPMAssertionLevelOn),
                reason,
                &createdDisplayAssertionID
            )

            guard displayResult == kIOReturnSuccess else {
                IOPMAssertionRelease(idleAssertionID)
                throw SleepAssertionError.creationFailed(type: "NoDisplaySleep", code: displayResult)
            }

            displayAssertionID = createdDisplayAssertionID
        }

        noIdleSleepAssertionID = idleAssertionID
        noDisplaySleepAssertionID = displayAssertionID
        activeMode = mode
    }

    func deactivate() {
        if let idleAssertionID = noIdleSleepAssertionID {
            IOPMAssertionRelease(idleAssertionID)
            noIdleSleepAssertionID = nil
        }

        if let displayAssertionID = noDisplaySleepAssertionID {
            IOPMAssertionRelease(displayAssertionID)
            noDisplaySleepAssertionID = nil
        }

        activeMode = nil
    }

    deinit {
        deactivate()
    }
}

@MainActor
@main
final class MethylphenidateApp: NSObject, NSApplicationDelegate {
    private let preferences = AppPreferences()
    private let launchAtLoginController = LaunchAtLoginController()
    private let sleepAssertionController = SleepAssertionController()
    private let timerPresets = [15, 30, 60]

    private var selectedMode: KeepAwakeMode = .systemAndDisplay
    private var statusItem: NSStatusItem?
    private var toggleItem: NSMenuItem?
    private var modeItems: [KeepAwakeMode: NSMenuItem] = [:]
    private var timerStatusItem: NSMenuItem?
    private var noTimerItem: NSMenuItem?
    private var timerItems: [Int: NSMenuItem] = [:]
    private var launchAtLoginItem: NSMenuItem?
    private var launchToggleItem: NSMenuItem?

    private var countdownEndDate: Date?
    private var activeTimerMinutes: Int?
    private var countdownTimer: Timer?
    private var countdownTicker: Timer?

    static func main() {
        let app = NSApplication.shared
        let delegate = MethylphenidateApp()
        app.delegate = delegate
        app.run()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApplication.shared.setActivationPolicy(.accessory)
        selectedMode = preferences.preferredMode
        configureStatusBar()

        if preferences.enableKeepAwakeOnLaunch {
            applyKeepAwake(enabled: true)
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        stopCountdown()
        sleepAssertionController.deactivate()
    }

    private func configureStatusBar() {
        let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        self.statusItem = statusItem

        let menu = NSMenu()

        let toggleItem = NSMenuItem(title: "", action: #selector(toggleKeepAwake), keyEquivalent: "")
        toggleItem.target = self
        self.toggleItem = toggleItem
        menu.addItem(toggleItem)

        menu.addItem(.separator())

        let modeSectionTitle = NSMenuItem(title: "Mode", action: nil, keyEquivalent: "")
        modeSectionTitle.isEnabled = false
        menu.addItem(modeSectionTitle)

        for mode in KeepAwakeMode.allCases {
            let modeItem = NSMenuItem(title: mode.menuTitle, action: #selector(selectMode(_:)), keyEquivalent: "")
            modeItem.representedObject = mode.rawValue
            modeItem.target = self
            modeItems[mode] = modeItem
            menu.addItem(modeItem)
        }

        menu.addItem(.separator())

        let timerSectionTitle = NSMenuItem(title: "Timer", action: nil, keyEquivalent: "")
        timerSectionTitle.isEnabled = false
        menu.addItem(timerSectionTitle)

        let timerStatusItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
        timerStatusItem.isEnabled = false
        self.timerStatusItem = timerStatusItem
        menu.addItem(timerStatusItem)

        let noTimerItem = NSMenuItem(title: "No Timer", action: #selector(clearTimer), keyEquivalent: "")
        noTimerItem.target = self
        self.noTimerItem = noTimerItem
        menu.addItem(noTimerItem)

        for minutes in timerPresets {
            let timerItem = NSMenuItem(
                title: "Keep Awake for \(minutes) Minutes",
                action: #selector(startTimer(_:)),
                keyEquivalent: ""
            )
            timerItem.representedObject = minutes
            timerItem.target = self
            timerItems[minutes] = timerItem
            menu.addItem(timerItem)
        }

        menu.addItem(.separator())

        let launchToggleItem = NSMenuItem(
            title: "Enable Keep Awake at Launch",
            action: #selector(toggleEnableKeepAwakeOnLaunch),
            keyEquivalent: ""
        )
        launchToggleItem.target = self
        self.launchToggleItem = launchToggleItem
        menu.addItem(launchToggleItem)

        let launchAtLoginItem = NSMenuItem(
            title: "Launch at Login",
            action: #selector(toggleLaunchAtLogin),
            keyEquivalent: ""
        )
        launchAtLoginItem.target = self
        self.launchAtLoginItem = launchAtLoginItem
        menu.addItem(launchAtLoginItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(title: "Quit Methylphenidate", action: #selector(quit), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        statusItem.menu = menu
        refreshMenuState()
    }

    @objc
    private func toggleKeepAwake() {
        if sleepAssertionController.isActive {
            applyKeepAwake(enabled: false)
        } else {
            applyKeepAwake(enabled: true)
        }
    }

    @objc
    private func selectMode(_ sender: NSMenuItem) {
        guard
            let rawValue = sender.representedObject as? String,
            let mode = KeepAwakeMode(rawValue: rawValue)
        else {
            return
        }

        selectedMode = mode
        preferences.preferredMode = mode

        if sleepAssertionController.isActive {
            applyKeepAwake(enabled: true, clearTimerWhenDisabling: false)
        } else {
            refreshMenuState()
        }
    }

    @objc
    private func startTimer(_ sender: NSMenuItem) {
        guard let minutes = sender.representedObject as? Int else { return }
        startTimedSession(minutes: minutes)
    }

    @objc
    private func clearTimer() {
        stopCountdown()
        refreshMenuState()
    }

    @objc
    private func toggleEnableKeepAwakeOnLaunch() {
        preferences.enableKeepAwakeOnLaunch.toggle()
        refreshMenuState()
    }

    @objc
    private func toggleLaunchAtLogin() {
        do {
            let nextValue = !launchAtLoginController.isEnabled
            try launchAtLoginController.setEnabled(nextValue)
        } catch {
            presentErrorAlert(message: error.localizedDescription)
        }

        refreshMenuState()
    }

    @objc
    private func updateCountdownTick() {
        guard let countdownEndDate = countdownEndDate else {
            stopCountdown()
            refreshMenuState()
            return
        }

        if Date() >= countdownEndDate {
            handleCountdownExpired()
            return
        }

        refreshMenuState()
    }

    @objc
    private func handleCountdownExpired() {
        stopCountdown()

        if sleepAssertionController.isActive {
            applyKeepAwake(enabled: false, clearTimerWhenDisabling: false)
        } else {
            refreshMenuState()
        }
    }

    @objc
    private func quit() {
        NSApplication.shared.terminate(nil)
    }

    private func applyKeepAwake(enabled: Bool, clearTimerWhenDisabling: Bool = true) {
        do {
            if enabled {
                try sleepAssertionController.activate(mode: selectedMode)
            } else {
                if clearTimerWhenDisabling {
                    stopCountdown()
                }

                sleepAssertionController.deactivate()
            }
        } catch {
            if clearTimerWhenDisabling {
                stopCountdown()
            }

            sleepAssertionController.deactivate()
            presentErrorAlert(message: error.localizedDescription)
        }

        refreshMenuState()
    }

    private func startTimedSession(minutes: Int) {
        countdownEndDate = Date().addingTimeInterval(Double(minutes * 60))
        activeTimerMinutes = minutes
        configureCountdownTimers()

        if sleepAssertionController.isActive {
            refreshMenuState()
        } else {
            applyKeepAwake(enabled: true, clearTimerWhenDisabling: false)
        }
    }

    private func configureCountdownTimers() {
        countdownTimer?.invalidate()
        countdownTimer = nil

        countdownTicker?.invalidate()
        countdownTicker = nil

        guard let countdownEndDate = countdownEndDate else { return }

        let endInterval = max(countdownEndDate.timeIntervalSinceNow, 0.1)

        let countdownTimer = Timer(
            timeInterval: endInterval,
            target: self,
            selector: #selector(handleCountdownExpired),
            userInfo: nil,
            repeats: false
        )
        RunLoop.main.add(countdownTimer, forMode: .common)
        self.countdownTimer = countdownTimer

        let countdownTicker = Timer(
            timeInterval: 1.0,
            target: self,
            selector: #selector(updateCountdownTick),
            userInfo: nil,
            repeats: true
        )
        RunLoop.main.add(countdownTicker, forMode: .common)
        self.countdownTicker = countdownTicker
    }

    private func stopCountdown() {
        countdownTimer?.invalidate()
        countdownTimer = nil

        countdownTicker?.invalidate()
        countdownTicker = nil

        countdownEndDate = nil
        activeTimerMinutes = nil
    }

    private func refreshMenuState() {
        let isActive = sleepAssertionController.isActive

        if isActive, let countdownEndDate = countdownEndDate {
            statusItem?.button?.title = "MPH \(remainingTimeLabel(until: countdownEndDate))"
        } else {
            statusItem?.button?.title = isActive ? "MPH ON" : "MPH OFF"
        }

        toggleItem?.state = isActive ? .on : .off
        toggleItem?.title = isActive ? "Disable Keep Awake" : "Enable Keep Awake"

        for (mode, item) in modeItems {
            item.state = selectedMode == mode ? .on : .off
        }

        if let countdownEndDate = countdownEndDate {
            timerStatusItem?.title = "Timer: \(remainingTimeLabel(until: countdownEndDate)) left"
            noTimerItem?.state = .off

            for (_, item) in timerItems {
                item.state = .off
            }

            if let activeTimerMinutes = activeTimerMinutes {
                timerItems[activeTimerMinutes]?.state = .on
            }
        } else {
            timerStatusItem?.title = "Timer: Off"
            noTimerItem?.state = .on

            for (_, item) in timerItems {
                item.state = .off
            }
        }

        launchToggleItem?.state = preferences.enableKeepAwakeOnLaunch ? .on : .off

        if launchAtLoginController.isAvailable {
            launchAtLoginItem?.title = "Launch at Login"
            launchAtLoginItem?.isEnabled = true
            launchAtLoginItem?.state = launchAtLoginController.isEnabled ? .on : .off
        } else {
            launchAtLoginItem?.title = "Launch at Login (requires .app)"
            launchAtLoginItem?.isEnabled = false
            launchAtLoginItem?.state = .off
        }
    }

    private func remainingTimeLabel(until endDate: Date) -> String {
        let seconds = max(Int(ceil(endDate.timeIntervalSinceNow)), 0)

        if seconds >= 3600 {
            let hours = seconds / 3600
            let minutes = (seconds % 3600) / 60
            if minutes > 0 {
                return "\(hours)h \(minutes)m"
            }
            return "\(hours)h"
        }

        if seconds >= 60 {
            return "\(seconds / 60)m"
        }

        return "\(seconds)s"
    }

    private func presentErrorAlert(message: String) {
        let alert = NSAlert()
        alert.messageText = "Methylphenidate Error"
        alert.informativeText = message
        alert.alertStyle = .warning
        alert.runModal()
    }
}
