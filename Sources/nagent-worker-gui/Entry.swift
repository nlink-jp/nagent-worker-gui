import AppKit
import NagentWorkerCore

@main
@MainActor
enum Main {
    static func main() {
        if let argument = CommandLine.arguments.dropFirst().first {
            switch argument {
            case "--version": print("nagent-worker-gui version \(appVersion)")
            case "--help": print(usage)
            default:
                FileHandle.standardError.write(Data("nagent-worker-gui: unknown argument\n\(usage)\n".utf8))
                exit(2)
            }
            exit(0)
        }
        // Two copies would show two symbols and ask twice.
        // LSMultipleInstancesProhibited stops what goes through
        // LaunchServices; this stops the rest.
        if let id = Bundle.main.bundleIdentifier {
            let own = ProcessInfo.processInfo.processIdentifier
            if let other = NSRunningApplication.runningApplications(withBundleIdentifier: id).first(where: { $0.processIdentifier != own }) {
                FileHandle.standardError.write(Data("nagent-worker-gui: already running (pid \(other.processIdentifier))\n".utf8))
                exit(0)
            }
        }
        let app = NSApplication.shared
        let controller = AppController()
        app.delegate = controller
        app.setActivationPolicy(.accessory)
        withExtendedLifetime(controller) { app.run() }
    }

    static let usage = """
        Usage:
          nagent-worker-gui             start the menu bar app
          nagent-worker-gui --version   print the version
          nagent-worker-gui --help      print this help
        """
}

/// The bundle's version, or "dev" when run without one.
let appVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
