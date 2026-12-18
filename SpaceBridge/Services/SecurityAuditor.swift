import AppKit
import Foundation
import Security
import SQLite3

/// How much attention a finding needs.
enum SecurityLevel: Int, Sendable, Comparable, CaseIterable {
    case risky = 0
    case review = 1
    case ok = 2

    static func < (lhs: SecurityLevel, rhs: SecurityLevel) -> Bool { lhs.rawValue < rhs.rawValue }

    var title: String {
        switch self {
        case .risky: return "Risky"
        case .review: return "Review"
        case .ok: return "OK"
        }
    }

    var symbolName: String {
        switch self {
        case .risky: return "exclamationmark.octagon.fill"
        case .review: return "exclamationmark.triangle.fill"
        case .ok: return "checkmark.circle.fill"
        }
    }
}

enum SecurityArea: String, Sendable, CaseIterable, Identifiable {
    case protections = "Built-in Protection"
    case remoteAccess = "Remote Access & Sharing"
    case permissions = "Privacy Permissions"
    case startup = "Startup & Background Items"
    case extensions = "System Extensions"
    case apps = "App Signatures"

    var id: String { rawValue }

    var symbolName: String {
        switch self {
        case .protections: return "checkmark.shield"
        case .remoteAccess: return "display.2"
        case .permissions: return "hand.raised"
        case .startup: return "power"
        case .extensions: return "puzzlepiece.extension"
        case .apps: return "signature"
        }
    }

    var explanation: String {
        switch self {
        case .protections: return "The protections built into macOS. Together they block most malware."
        case .remoteAccess: return "Ways another person or computer can connect to this Mac."
        case .permissions: return "Apps you've allowed to record the screen, control the Mac, see keystrokes, read all files, or use the camera and microphone."
        case .startup: return "Programs that start by themselves when you log in or the Mac starts. Malware usually hides here."
        case .extensions: return "Extensions that can see or redirect network traffic or add system features."
        case .apps: return "Apps whose code signature is missing or broken. A broken signature means the app was changed after its developer signed it."
        }
    }
}

struct SecurityFinding: Identifiable, Sendable {
    let id = UUID()
    var area: SecurityArea
    var level: SecurityLevel
    var title: String
    var detail: String
    /// File to reveal (and, when `canTrash`, to move to the Trash).
    var path: String?
    /// `x-apple.systempreferences:` URL for the setting that controls this item.
    var settingsURL: String?
    var canTrash = false
}

struct SecurityReport: Sendable {
    var findings: [SecurityFinding]
    var date: Date
    /// False when SpaceBridge lacks Full Disk Access, so privacy permissions couldn't be read.
    var permissionsReadable: Bool

    func count(_ level: SecurityLevel) -> Int { findings.filter { $0.level == level }.count }
}

/// Checks the Mac for signs of malware and unwanted access. Read-only: it reads settings, property lists
/// and code signatures, and runs only macOS's own status commands. It changes nothing and uses no network.
enum SecurityAuditor {
    static func run(progress: @escaping @Sendable (String) -> Void) -> SecurityReport {
        var findings: [SecurityFinding] = []
        progress("built-in protection")
        findings += protections()
        progress("remote access")
        let apps = installedApps()
        findings += remoteAccess(apps: apps)
        progress("privacy permissions")
        let permissions = privacyPermissions()
        findings += permissions.findings
        progress("startup items")
        findings += startupItems()
        progress("system extensions")
        findings += systemExtensions()
        progress("app signatures")
        findings += appSignatures(apps: apps)
        return SecurityReport(findings: findings, date: Date(), permissionsReadable: permissions.readable)
    }

    // MARK: - Settings links

    enum Settings {
        static let security = "x-apple.systempreferences:com.apple.preference.security"
        static let firewall = "x-apple.systempreferences:com.apple.preference.security?Firewall"
        static let fileVault = "x-apple.systempreferences:com.apple.preference.security?FileVault"
        static let sharing = "x-apple.systempreferences:com.apple.Sharing-Settings.extension"
        static let loginItems = "x-apple.systempreferences:com.apple.LoginItems-Settings.extension"
        static let softwareUpdate = "x-apple.systempreferences:com.apple.Software-Update-Settings.extension"
        static func privacy(_ anchor: String) -> String { "x-apple.systempreferences:com.apple.preference.security?\(anchor)" }
    }

    // MARK: - Built-in protection

    static func protections() -> [SecurityFinding] {
        var result: [SecurityFinding] = []
        func add(_ level: SecurityLevel, _ title: String, _ detail: String, settings: String? = nil) {
            result.append(SecurityFinding(area: .protections, level: level, title: title, detail: detail, settingsURL: settings))
        }

        if let sip = command("/usr/bin/csrutil", ["status"]) {
            if sip.contains("enabled.") {
                add(.ok, "System Integrity Protection is on", "Stops anything, even with an administrator password, from changing macOS system files.")
            } else {
                add(.risky, "System Integrity Protection is off", "macOS system files can be changed, which malware uses to hide. Turn it back on from Recovery mode with “csrutil enable”, unless you turned it off on purpose.")
            }
        }
        if let gatekeeper = command("/usr/sbin/spctl", ["--status"]) {
            if gatekeeper.contains("assessments enabled") {
                add(.ok, "Gatekeeper is on", "Only apps from the App Store and identified developers open without a warning.")
            } else {
                add(.risky, "Gatekeeper is off", "Any app can open without a check, including malware. Turn it back on with “sudo spctl --master-enable” in Terminal.", settings: Settings.security)
            }
        }
        if let fileVault = command("/usr/bin/fdesetup", ["status"]) {
            if fileVault.contains("FileVault is On") {
                add(.ok, "FileVault is on", "Your disk is encrypted, so a lost or stolen Mac doesn't expose your files.")
            } else if fileVault.contains("FileVault is Off") {
                add(.review, "FileVault is off", "Anyone who gets hold of this Mac could read your files. Turn on FileVault to encrypt the disk.", settings: Settings.fileVault)
            }
        }
        if let firewall = command("/usr/libexec/ApplicationFirewall/socketfilterfw", ["--getglobalstate"]) {
            if firewall.contains("enabled") {
                add(.ok, "Firewall is on", "Unwanted incoming network connections are blocked.")
            } else {
                add(.review, "Firewall is off", "The firewall blocks unwanted incoming connections. It's off by default on Macs; turning it on is recommended, especially on public Wi-Fi.", settings: Settings.firewall)
            }
        }

        let xprotect = "/Library/Apple/System/Library/CoreServices/XProtect.bundle"
        if let info = NSDictionary(contentsOfFile: xprotect + "/Contents/Info.plist"),
           let version = info["CFBundleShortVersionString"] as? String {
            let modified = (try? FileManager.default.attributesOfItem(atPath: xprotect + "/Contents/Info.plist")[.modificationDate]) as? Date
            let age = modified.map { Date().timeIntervalSince($0) / 86_400 } ?? 0
            let when = modified.map { " Updated " + $0.formatted(date: .abbreviated, time: .omitted) + "." } ?? ""
            if age > 90 {
                add(.review, "XProtect may be out of date (version \(version))",
                    "XProtect is the malware scanner built into macOS. Its definitions haven't changed in \(Int(age)) days.\(when) Install updates and keep automatic security updates on.",
                    settings: Settings.softwareUpdate)
            } else {
                add(.ok, "XProtect malware scanning is active (version \(version))",
                    "macOS's built-in scanner checks apps and downloads against Apple's list of known malware.\(when)")
            }
        }

        let updates = UserDefaults(suiteName: "/Library/Preferences/com.apple.SoftwareUpdate")
        let critical = updates?.object(forKey: "CriticalUpdateInstall") as? Bool
        let config = updates?.object(forKey: "ConfigDataInstall") as? Bool
        if critical == false || config == false {
            add(.review, "Automatic security updates are off",
                "Security responses and malware definitions aren't installed automatically. Turn on “Install Security Responses and system files” in Software Update ▸ Automatic Updates.",
                settings: Settings.softwareUpdate)
        } else {
            add(.ok, "Automatic security updates are on", "Security responses and malware definitions install by themselves.")
        }
        return result
    }

    // MARK: - Remote access

    /// Substrings (lower-cased) that identify remote-control software in a bundle id, name, label or path.
    static let remoteAccessKeywords: [(keyword: String, name: String)] = [
        ("teamviewer", "TeamViewer"), ("anydesk", "AnyDesk"), ("rustdesk", "RustDesk"), ("splashtop", "Splashtop"),
        ("logmein", "LogMeIn"), ("gotomypc", "GoToMyPC"), ("screenconnect", "ScreenConnect"), ("connectwise", "ConnectWise"),
        ("realvnc", "RealVNC"), ("vncserver", "VNC Server"), ("tightvnc", "TightVNC"), ("chromeremotedesktop", "Chrome Remote Desktop"),
        ("chrome remote desktop", "Chrome Remote Desktop"), ("parsec", "Parsec"), ("jump desktop connect", "Jump Desktop Connect"),
        ("com.p5sys.jump.connect", "Jump Desktop Connect"), ("zohoassist", "Zoho Assist"), ("zoho assist", "Zoho Assist"),
        ("bomgar", "BeyondTrust"), ("beyondtrust", "BeyondTrust"), ("remoteutilities", "Remote Utilities"), ("dwservice", "DWService"),
        ("dwagent", "DWService"), ("supremo", "Supremo"), ("ammyy", "Ammyy Admin"), ("ultraviewer", "UltraViewer"), ("remotepc", "RemotePC"),
        ("netsupport", "NetSupport"), ("nomachine", "NoMachine"), ("meshagent", "MeshCentral"), ("ngrok", "ngrok"), ("remotix", "Remotix"),
        ("atera", "Atera"), ("ninjarmm", "NinjaOne"), ("kaseya", "Kaseya"),
    ]

    static func remoteAccessName(in text: String) -> String? {
        let lowered = text.lowercased()
        return remoteAccessKeywords.first { lowered.contains($0.keyword) }?.name
    }

    struct InstalledApp: Sendable {
        var path: String
        var name: String
        var bundleID: String?
    }

    static func installedApps() -> [InstalledApp] {
        let scanner = ApplicationScanner(searchDirectories: ["/Applications", NSHomeDirectory() + "/Applications"])
        return scanner.findApplicationBundles().map { path in
            let info = NSDictionary(contentsOfFile: path + "/Contents/Info.plist")
            let name = (info?["CFBundleName"] as? String) ?? (path.lastPathComponentString as NSString).deletingPathExtension
            return InstalledApp(path: path, name: name, bundleID: info?["CFBundleIdentifier"] as? String)
        }
    }

    static func remoteAccess(apps: [InstalledApp]) -> [SecurityFinding] {
        var result: [SecurityFinding] = []

        // macOS sharing services. `print-disabled` lists services whose on/off state was changed from the default (off).
        let disabled = command("/bin/launchctl", ["print-disabled", "system"]) ?? ""
        func isOn(_ label: String) -> Bool {
            for line in disabled.split(separator: "\n") where line.contains("\"\(label)\"") {
                return line.contains("=> enabled") || line.contains("=> false")
            }
            return false
        }
        let services = [("com.openssh.sshd", "Remote Login (SSH)", "Anyone with a user name and password on this Mac can log in over the network and run commands."),
                        ("com.apple.screensharing", "Screen Sharing", "Other computers can view and control this Mac's screen."),
                        ("com.apple.smbd", "File Sharing", "Other computers on the network can open shared folders.")]
        var anyOn = false
        for (label, name, detail) in services where isOn(label) {
            anyOn = true
            result.append(SecurityFinding(area: .remoteAccess, level: .review, title: "\(name) is on",
                                          detail: detail + " Turn it off in Sharing settings if you don't use it.", settingsURL: Settings.sharing))
        }
        if !anyOn {
            result.append(SecurityFinding(area: .remoteAccess, level: .ok, title: "Remote Login, Screen Sharing and File Sharing are off",
                                          detail: "No one can log in to or view this Mac through macOS's own sharing services."))
        }

        for app in apps {
            guard let tool = remoteAccessName(in: (app.bundleID ?? "") + " " + app.name) else { continue }
            result.append(SecurityFinding(area: .remoteAccess, level: .review, title: "\(app.name) is installed",
                                          detail: "\(tool) lets someone see and control this Mac from anywhere. Scammers often ask people to install it. Keep it only if you installed it yourself and still use it.",
                                          path: app.path, canTrash: true))
        }
        return result
    }

    // MARK: - Privacy permissions (TCC)

    private struct PermissionKind {
        var name: String
        var anchor: String
        /// Permissions that let an app spy on or control the Mac.
        var sensitive: Bool
    }

    private static let permissionKinds: [String: PermissionKind] = [
        "kTCCServiceScreenCapture": PermissionKind(name: "Screen Recording", anchor: "Privacy_ScreenCapture", sensitive: true),
        "kTCCServiceAccessibility": PermissionKind(name: "Accessibility (control the Mac)", anchor: "Privacy_Accessibility", sensitive: true),
        "kTCCServiceListenEvent": PermissionKind(name: "Input Monitoring (keystrokes)", anchor: "Privacy_ListenEvent", sensitive: true),
        "kTCCServicePostEvent": PermissionKind(name: "Send keystrokes", anchor: "Privacy_Accessibility", sensitive: true),
        "kTCCServiceSystemPolicyAllFiles": PermissionKind(name: "Full Disk Access", anchor: "Privacy_AllFiles", sensitive: true),
        "kTCCServiceCamera": PermissionKind(name: "Camera", anchor: "Privacy_Camera", sensitive: false),
        "kTCCServiceMicrophone": PermissionKind(name: "Microphone", anchor: "Privacy_Microphone", sensitive: false),
    ]

    static func privacyPermissions() -> (findings: [SecurityFinding], readable: Bool) {
        let databases = [NSHomeDirectory() + "/Library/Application Support/com.apple.TCC/TCC.db",
                         "/Library/Application Support/com.apple.TCC/TCC.db"]
        var grants: [String: (type: Int, services: Set<String>)] = [:]
        var readable = false
        for path in databases {
            guard let rows = readGrants(databasePath: path) else { continue }
            readable = true
            for row in rows where permissionKinds[row.service] != nil {
                grants[row.client, default: (row.clientType, [])].services.insert(row.service)
            }
        }
        guard readable else {
            return ([SecurityFinding(area: .permissions, level: .review, title: "Can't read privacy permissions",
                                     detail: "macOS only lets apps with Full Disk Access see which apps can record the screen, read keystrokes or use the camera. Give SpaceBridge Full Disk Access, reopen it and scan again.",
                                     settingsURL: Settings.privacy("Privacy_AllFiles"))], false)
        }

        let ownID = Bundle.main.bundleIdentifier
        var result: [SecurityFinding] = []
        for (client, grant) in grants where client != ownID {
            let kinds = grant.services.compactMap { permissionKinds[$0] }
            let sensitive = kinds.contains(where: \.sensitive)
            let names = kinds.map(\.name).sorted().joined(separator: ", ")
            let anchor = (kinds.first(where: \.sensitive) ?? kinds.first)?.anchor ?? "Privacy"

            let path: String?
            if grant.type == 1 {
                path = client
            } else {
                path = NSWorkspace.shared.urlForApplication(withBundleIdentifier: client)?.path
            }
            let displayName = path.map { ($0.lastPathComponentString as NSString).deletingPathExtension } ?? client
            let remote = remoteAccessName(in: client + " " + (path ?? ""))

            var level: SecurityLevel
            var detail: String
            if let path, FileManager.default.fileExists(atPath: path) {
                let signing = ApplicationScanner.signingIdentity(for: path)
                let isApple = client.hasPrefix("com.apple.") || path.hasPrefix("/System/") || path.hasPrefix("/usr/")
                switch signing.status {
                case .unsigned, .adHoc, .invalid:
                    level = sensitive ? .risky : .review
                    detail = "Not signed by an identified developer, yet it can use: \(names). Remove the permission unless you know exactly what this program is."
                default:
                    if isApple {
                        level = .ok
                        detail = "Part of macOS. Can use: \(names)."
                    } else {
                        level = sensitive ? .review : .ok
                        let developer = signing.developer.map { " by \($0)" } ?? ""
                        detail = "Signed\(developer). Can use: \(names). Make sure you recognise it and still want it to have this access."
                    }
                }
                if let remote {
                    level = min(level, .review)
                    detail = "\(remote) remote-control software with: \(names). Someone connected to it can see and control this Mac. Keep it only if you set it up yourself."
                }
            } else {
                level = .review
                detail = "Has \(names), but the app is no longer installed. Remove the leftover permission in System Settings."
            }
            result.append(SecurityFinding(area: .permissions, level: level, title: displayName, detail: detail,
                                          path: path, settingsURL: Settings.privacy(anchor)))
        }
        return (result.sorted { ($0.level, $0.title.lowercased()) < ($1.level, $1.title.lowercased()) }, true)
    }

    private struct GrantRow { var service: String; var client: String; var clientType: Int }

    /// Opens a TCC database read-only. Returns nil when macOS doesn't allow reading it (no Full Disk Access).
    private static func readGrants(databasePath: String) -> [GrantRow]? {
        var handle: OpaquePointer?
        let uri = "file:" + (databasePath.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? databasePath) + "?mode=ro"
        guard sqlite3_open_v2(uri, &handle, SQLITE_OPEN_READONLY | SQLITE_OPEN_URI, nil) == SQLITE_OK else {
            sqlite3_close(handle)
            return nil
        }
        defer { sqlite3_close(handle) }
        sqlite3_busy_timeout(handle, 2_000)
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(handle, "SELECT service, client, client_type FROM access WHERE auth_value = 2", -1, &statement, nil) == SQLITE_OK else {
            return nil
        }
        defer { sqlite3_finalize(statement) }
        var rows: [GrantRow] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            guard let service = sqlite3_column_text(statement, 0), let client = sqlite3_column_text(statement, 1) else { continue }
            rows.append(GrantRow(service: String(cString: service), client: String(cString: client),
                                 clientType: Int(sqlite3_column_int(statement, 2))))
        }
        return rows
    }

    // MARK: - Startup & background items

    static let interpreters: Set<String> = ["sh", "bash", "zsh", "dash", "ksh", "csh", "tcsh", "osascript", "perl", "ruby", "python", "python2", "python3", "node", "env"]
    static let suspiciousScriptWords = ["curl ", "wget ", "base64", "osascript -e", "eval ", "http://", "https://", "/tmp/", "| sh", "|sh", "| bash", "nohup "]
    static let suspiciousLocations = ["/tmp/", "/private/tmp/", "/var/tmp/", "/private/var/tmp/", "/Users/Shared/"]
    static let packageManagerPrefixes = ["/opt/homebrew/", "/usr/local/Cellar/", "/usr/local/opt/", "/opt/local/", "/nix/"]

    static func startupItems() -> [SecurityFinding] {
        let home = NSHomeDirectory()
        let folders = [(home + "/Library/LaunchAgents", true), ("/Library/LaunchAgents", false), ("/Library/LaunchDaemons", false)]
        var result: [SecurityFinding] = []
        for (folder, userOwned) in folders {
            guard let names = try? FileManager.default.contentsOfDirectory(atPath: folder) else { continue }
            for name in names.sorted() where name.hasSuffix(".plist") {
                let plistPath = folder + "/" + name
                result.append(assessLaunchItem(plistPath: plistPath, userOwned: userOwned))
            }
        }
        result.append(SecurityFinding(area: .startup, level: .ok, title: "Also check Login Items",
                                      detail: "Apps that open at login and background items added by apps are listed in System Settings ▸ General ▸ Login Items & Extensions. macOS doesn't let other apps read that list.",
                                      settingsURL: Settings.loginItems))
        return result
    }

    static func assessLaunchItem(plistPath: String, userOwned: Bool) -> SecurityFinding {
        let fileName = plistPath.lastPathComponentString
        var finding = SecurityFinding(area: .startup, level: .ok, title: fileName, detail: "", path: plistPath, canTrash: userOwned)
        let afterRemoval = userOwned ? " Moving it to the Trash stops it after you log out or restart." : " Removing it needs an administrator password."
        guard let plist = NSDictionary(contentsOfFile: plistPath) else {
            finding.level = .review
            finding.detail = "This startup file couldn't be read. Check what it is." + afterRemoval
            return finding
        }
        let label = plist["Label"] as? String ?? fileName
        let arguments = (plist["ProgramArguments"] as? [String]) ?? []
        var program = (plist["Program"] as? String) ?? arguments.first ?? ""
        // Items registered by apps through SMAppService name their program relative to the app bundle.
        if program.isEmpty, let relative = plist["BundleProgram"] as? String,
           let owner = (plist["AssociatedBundleIdentifiers"] as? [String])?.first ?? (plist["AssociatedBundleIdentifiers"] as? String),
           let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: owner) {
            program = appURL.appendingPathComponent(relative).path
        }
        let commandLine = ([program] + arguments.dropFirst()).joined(separator: " ")
        finding.title = label

        let executableName = program.lastPathComponentString
        let isScript = interpreters.contains(executableName) || executableName.hasPrefix("python")
        let lowered = commandLine.lowercased()

        if suspiciousLocations.contains(where: { program.hasPrefix($0) }) || program.split(separator: "/").dropLast().contains(where: { $0.hasPrefix(".") }) {
            finding.level = .risky
            finding.detail = "Starts a program from a temporary, shared or hidden folder: \(program). Real apps don't do this; malware often does." + afterRemoval
            return finding
        }
        if isScript && suspiciousScriptWords.contains(where: { lowered.contains($0) }) {
            finding.level = .risky
            finding.detail = "Runs a script that downloads or decodes something each time it starts: \(commandLine.prefix(200)). This is a common malware pattern." + afterRemoval
            return finding
        }
        if let remote = remoteAccessName(in: label + " " + program) {
            finding.level = .review
            finding.detail = "Starts \(remote) remote-control software in the background, so this Mac can be reached from anywhere. Keep it only if you set it up yourself."
            return finding
        }
        if isScript {
            finding.level = .review
            finding.detail = "Runs a script at startup: \(commandLine.prefix(200)). Make sure you know what set it up." + afterRemoval
            return finding
        }
        guard !program.isEmpty, FileManager.default.fileExists(atPath: program) else {
            finding.level = .review
            finding.detail = "Leftover: the program it starts (\(program.isEmpty ? "none" : program)) no longer exists, usually because its app was deleted. It's safe to remove." + afterRemoval
            return finding
        }
        if packageManagerPrefixes.contains(where: { program.hasPrefix($0) }) {
            finding.detail = "Installed by a package manager such as Homebrew: \(program)."
            return finding
        }
        let signing = ApplicationScanner.signingIdentity(for: program)
        switch signing.status {
        case .unsigned, .adHoc, .invalid:
            finding.level = .review
            finding.detail = "Starts a program that isn't signed by an identified developer: \(program). Keep it only if you know what it is." + afterRemoval
        default:
            let developer = signing.developer.map { "Signed by \($0)" } ?? "Signed"
            finding.detail = "\(developer). Starts \(program)."
        }
        return finding
    }

    // MARK: - System extensions

    static func systemExtensions() -> [SecurityFinding] {
        guard let output = command("/usr/bin/systemextensionsctl", ["list"]) else { return [] }
        var result: [SecurityFinding] = []
        for line in output.split(separator: "\n") where line.contains("\t[") && !line.contains("[terminated") {
            let columns = line.split(separator: "\t", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
            guard columns.count >= 6, columns[2] != "teamID" else { continue }
            let team = columns[2]
            let bundle = columns[3].components(separatedBy: " (").first ?? columns[3]
            let name = columns[4]
            let state = columns[5].trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
            let isNetwork = bundle.lowercased().contains("network") || name.lowercased().contains("network")
            let detail = (isNetwork
                ? "A network extension (VPN, firewall, filter or proxy). It can see or redirect this Mac's internet traffic."
                : "A system extension that adds low-level features to macOS.")
                + " Team \(team), \(bundle), \(state). Keep it if you recognise the app it came with."
            result.append(SecurityFinding(area: .extensions, level: .review, title: name.isEmpty ? bundle : name, detail: detail,
                                          settingsURL: Settings.loginItems))
        }
        return result
    }

    // MARK: - App signatures

    static func appSignatures(apps: [InstalledApp]) -> [SecurityFinding] {
        var result: [SecurityFinding] = []
        var trusted = 0
        let ownID = Bundle.main.bundleIdentifier
        for app in apps where app.bundleID != ownID {
            var staticCode: SecStaticCode?
            guard SecStaticCodeCreateWithPath(URL(fileURLWithPath: app.path) as CFURL, SecCSFlags(), &staticCode) == errSecSuccess,
                  let staticCode else { continue }
            let validity = SecStaticCodeCheckValidity(staticCode, SecCSFlags(rawValue: kSecCSDoNotValidateResources), nil)
            let identity = ApplicationScanner.signingIdentity(for: app.path)
            if validity == OSStatus(errSecCSUnsigned) || identity.status == CodeSignatureStatus.unsigned {
                result.append(SecurityFinding(area: .apps, level: .review, title: app.name,
                                              detail: "Not signed at all, so macOS can't tell who made it or whether it was changed. Keep it only if you know where it came from.",
                                              path: app.path, canTrash: true))
            } else if validity != errSecSuccess {
                let reason = SecCopyErrorMessageString(validity, nil) as String? ?? "OSStatus \(validity)"
                result.append(SecurityFinding(area: .apps, level: .risky, title: app.name,
                                              detail: "Its signature is broken (\(reason)): the app was changed after its developer signed it. Reinstall it from the developer, or remove it.",
                                              path: app.path, canTrash: true))
            } else if identity.status == CodeSignatureStatus.adHoc {
                result.append(SecurityFinding(area: .apps, level: .review, title: app.name,
                                              detail: "Signed without a developer identity (ad-hoc). Common for apps you built yourself or open-source builds; keep it only if you know where it came from.",
                                              path: app.path, canTrash: true))
            } else {
                trusted += 1
            }
        }
        result.insert(SecurityFinding(area: .apps, level: .ok, title: "\(trusted) apps are signed by identified developers",
                                      detail: "Their signatures are intact, so they haven't been changed since their developers signed them."), at: 0)
        return result
    }

    // MARK: - Helpers

    /// Runs one of macOS's own read-only status commands and returns its output.
    static func command(_ path: String, _ arguments: [String]) -> String? {
        guard FileManager.default.isExecutableFile(atPath: path) else { return nil }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        do { try process.run() } catch { return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return String(decoding: data, as: UTF8.self)
    }
}
