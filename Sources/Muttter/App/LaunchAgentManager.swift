import Foundation

// Manages auto-launch at login via LaunchAgent plist
class LaunchAgentManager {

    static let shared = LaunchAgentManager()

    private let plistID = "com.creatigo.muttter"

    private var plistURL: URL {
        let launchAgentsDir = FileManager.default
            .homeDirectoryForCurrentUser
            .appendingPathComponent("Library/LaunchAgents")
        return launchAgentsDir.appendingPathComponent("\(plistID).plist")
    }

    var isEnabled: Bool {
        FileManager.default.fileExists(atPath: plistURL.path)
    }

    func setEnabled(_ enabled: Bool) {
        if enabled {
            install()
        } else {
            uninstall()
        }
    }

    private func install() {
        guard let appPath = Bundle.main.bundlePath as String? else { return }

        let launchAgentsDir = plistURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(
            at: launchAgentsDir,
            withIntermediateDirectories: true
        )

        let plist: [String: Any] = [
            "Label": plistID,
            "ProgramArguments": ["\(appPath)/Contents/MacOS/Muttter"],
            "RunAtLoad": true,
            "KeepAlive": false,
            "StandardOutPath": "/tmp/com.creatigo.muttter.log",
            "StandardErrorPath": "/tmp/com.creatigo.muttter.error.log"
        ]

        do {
            let data = try PropertyListSerialization.data(
                fromPropertyList: plist,
                format: .xml,
                options: 0
            )
            try data.write(to: plistURL)
        } catch {
            print("[LaunchAgent] Install failed: \(error)")
        }
    }

    private func uninstall() {
        try? FileManager.default.removeItem(at: plistURL)
    }
}
