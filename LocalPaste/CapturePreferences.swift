import Combine
import Foundation

struct ExcludedApplication: Codable, Hashable, Identifiable {
    let bundleIdentifier: String
    let name: String

    var id: String { bundleIdentifier }
}

@MainActor
final class CapturePreferences: ObservableObject {
    static let pausedKey = "monitorPaused"
    static let excludedApplicationsKey = "excludedApplications"
    static let excludedApplicationsDefaultsVersionKey = "excludedApplicationsDefaultsVersion"
    private let defaults: UserDefaults
    @Published var lastErrorMessage: String?
    @Published var isPaused: Bool {
        didSet { defaults.set(isPaused, forKey: Self.pausedKey) }
    }
    @Published private(set) var excludedApplications: [ExcludedApplication] {
        didSet { saveExcludedApplications() }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        isPaused = defaults.bool(forKey: Self.pausedKey)
        excludedApplications = Self.loadExcludedApplications(from: defaults)
    }

    func addExcludedApplication(bundleIdentifier: String, name: String) {
        guard !bundleIdentifier.isEmpty else { return }
        guard !excludedApplications.contains(where: { $0.bundleIdentifier == bundleIdentifier }) else { return }
        excludedApplications.append(ExcludedApplication(bundleIdentifier: bundleIdentifier, name: name))
    }

    func removeExcludedApplication(_ app: ExcludedApplication) {
        excludedApplications.removeAll { $0.bundleIdentifier == app.bundleIdentifier }
    }

    func isExcluded(bundleIdentifier: String?) -> Bool {
        guard let bundleIdentifier else { return false }
        return excludedApplications.contains { $0.bundleIdentifier == bundleIdentifier }
    }

    private func saveExcludedApplications() {
        do {
            defaults.set(try JSONEncoder().encode(excludedApplications), forKey: Self.excludedApplicationsKey)
        } catch {
            lastErrorMessage = "保存排除应用失败：\(error.localizedDescription)"
        }
    }

    private static func loadExcludedApplications(from defaults: UserDefaults) -> [ExcludedApplication] {
        let oldPasswordID = "com.agilebits.onepassword7"
        let currentPasswordID = "com.1password.1password"
        if let data = defaults.data(forKey: Self.excludedApplicationsKey),
           var apps = try? JSONDecoder().decode([ExcludedApplication].self, from: data) {
            if defaults.integer(forKey: Self.excludedApplicationsDefaultsVersionKey) < 1 {
                if apps.contains(where: { $0.bundleIdentifier == oldPasswordID }),
                   !apps.contains(where: { $0.bundleIdentifier == currentPasswordID }) {
                    apps.append(ExcludedApplication(bundleIdentifier: currentPasswordID, name: "1Password"))
                    if let migrated = try? JSONEncoder().encode(apps) {
                        defaults.set(migrated, forKey: Self.excludedApplicationsKey)
                    }
                }
                // Only migrate once, so a later manual removal remains respected.
                defaults.set(1, forKey: Self.excludedApplicationsDefaultsVersionKey)
            }
            return apps
        }
        defaults.set(1, forKey: Self.excludedApplicationsDefaultsVersionKey)
        return [
            ExcludedApplication(bundleIdentifier: oldPasswordID, name: "1Password 7"),
            ExcludedApplication(bundleIdentifier: currentPasswordID, name: "1Password"),
            ExcludedApplication(bundleIdentifier: "com.bitwarden.desktop", name: "Bitwarden"),
            ExcludedApplication(bundleIdentifier: "com.lastpass.LastPass", name: "LastPass")
        ]
    }
}
