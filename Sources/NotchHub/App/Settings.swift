import Foundation

/// UserDefaults keys shared by @AppStorage in views and by services.
enum SettingsKey {
    static let hoverDelay = "hoverDelay"
    static let claudeSessionBudget = "claudeSessionTokenBudget"
    static let claudeWeeklyBudget = "claudeWeeklyTokenBudget"
    static let pinnedApps = "pinnedApps"
    static let pinnedSites = "pinnedSites"
    static let shelfBookmarks = "shelfBookmarks"
    static let menuBarHiding = "menuBarHiding"
    static let menuBarTucked = "menuBarTucked"
    static let agentAlertSound = "agentAlertSound"
    static let hotKeyEnabled = "hotKeyEnabled"
    static let claudeServerLimits = "claudeServerLimits"
    /// "notched" (default: the built-in display, or the main one with the lid closed) or "all".
    static let notchDisplays = "notchDisplays"
    /// Seconds after showing the hidden section before it hides again; 0 = never.
    static let menuBarRehideAfter = "menuBarRehideAfter"
    static let claudeKeychainDenied = "claudeKeychainDenied"
    /// The setup checklist opens by itself once, on first launch.
    static let setupShown = "setupShown"
    /// Notify at 80% and 95% of a real limit window.
    static let limitNotifications = "limitNotifications"
    /// How often a menu bar move needed the ⌘-drag fallback (see MenuBarManager.move).
    static let menuBarDragFallbacks = "menuBarDragFallbacks"
    /// How often Now Playing had to fall back to Music and Spotify (see MediaService).
    static let mediaFallbacks = "mediaFallbacks"
    /// Show volume and mute changes in the collapsed notch.
    static let volumeInNotch = "volumeInNotch"
    /// The running timer, so it survives a quit: end time (seconds since 1970) and full length.
    static let timerEndsAt = "timerEndsAt"
    static let timerDuration = "timerDuration"
    /// The last length typed into the timer field, offered again next time.
    static let timerLastLength = "timerLastLength"
}

enum UsageSettings {
    static var hoverDelay: TimeInterval {
        UserDefaults.standard.object(forKey: SettingsKey.hoverDelay) as? Double ?? 0.15
    }

    /// 0 means "not set". Claude doesn't publish limits in tokens, so these are user estimates.
    static var claudeBudgets: (session: Int, weekly: Int) {
        (UserDefaults.standard.integer(forKey: SettingsKey.claudeSessionBudget),
         UserDefaults.standard.integer(forKey: SettingsKey.claudeWeeklyBudget))
    }
}
