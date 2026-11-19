import Foundation
import Security

/// One line in an app's verification report.
struct VerificationCheck: Identifiable, Sendable, Hashable {
    enum Status: Int, Sendable, Comparable {
        case pass, info, warning, failure
        static func < (lhs: Status, rhs: Status) -> Bool { lhs.rawValue < rhs.rawValue }

        var symbolName: String {
            switch self {
            case .pass: return "checkmark.circle.fill"
            case .info: return "info.circle.fill"
            case .warning: return "exclamationmark.triangle.fill"
            case .failure: return "xmark.octagon.fill"
            }
        }
    }

    var title: String
    var detail: String
    var status: Status
    var id: String { title }
}

enum VerificationVerdict: Int, Sendable, Comparable {
    case trusted, caution, problem
    static func < (lhs: VerificationVerdict, rhs: VerificationVerdict) -> Bool { lhs.rawValue < rhs.rawValue }

    var title: String {
        switch self {
        case .trusted: return "Verified"
        case .caution: return "Review"
        case .problem: return "Problem"
        }
    }

    var symbolName: String {
        switch self {
        case .trusted: return "checkmark.shield.fill"
        case .caution: return "exclamationmark.shield.fill"
        case .problem: return "xmark.shield.fill"
        }
    }
}

struct AppVerification: Identifiable, Sendable {
    var path: String
    var checks: [VerificationCheck]
    var verdict: VerificationVerdict
    var duration: TimeInterval
    var date: Date
    var id: String { path }

    /// Plain-text report for copying or sharing.
    func report(appName: String) -> String {
        var lines = ["SpaceBridge verification — \(appName)", path, "Result: \(verdict.title)", ""]
        for check in checks {
            let mark: String
            switch check.status {
            case .pass: mark = "PASS"
            case .info: mark = "INFO"
            case .warning: mark = "WARN"
            case .failure: mark = "FAIL"
            }
            lines.append("[\(mark)] \(check.title): \(check.detail)")
        }
        return lines.joined(separator: "\n")
    }
}

/// Deep, read-only checks of an application bundle. Nothing is modified and nothing leaves the Mac.
enum AppVerifier {
    private static let riskyEntitlements: [(key: String, meaning: String)] = [
        ("com.apple.security.cs.disable-library-validation", "can load code signed by anyone"),
        ("com.apple.security.cs.allow-dyld-environment-variables", "accepts DYLD_* environment overrides"),
        ("com.apple.security.cs.allow-unsigned-executable-memory", "can run unsigned code in memory"),
        ("com.apple.security.cs.disable-executable-page-protection", "memory protection disabled"),
        ("com.apple.security.get-task-allow", "debug build: other processes can attach"),
        ("com.apple.security.cs.debugger", "can debug other apps"),
    ]

    static func verify(_ app: ApplicationInfo) -> AppVerification {
        let started = Date()
        var checks: [VerificationCheck] = []
        let path = app.path

        guard FileManager.default.fileExists(atPath: path) else {
            return AppVerification(path: path, checks: [
                VerificationCheck(title: "Bundle", detail: "This app no longer exists on disk.", status: .failure)],
                verdict: .problem, duration: 0, date: started)
        }

        var staticCode: SecStaticCode?
        guard SecStaticCodeCreateWithPath(URL(fileURLWithPath: path) as CFURL, SecCSFlags(), &staticCode) == errSecSuccess,
              let staticCode else {
            return AppVerification(path: path, checks: [
                VerificationCheck(title: "Bundle", detail: "The bundle could not be read.", status: .failure)],
                verdict: .problem, duration: Date().timeIntervalSince(started), date: started)
        }

        // 1. Signature integrity: hashes every file, nested code and all architectures.
        let flags = SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSStrictValidate | kSecCSCheckNestedCode)
        var validationError: Unmanaged<CFError>?
        let validity = SecStaticCodeCheckValidityWithErrors(staticCode, flags, nil, &validationError)
        let isUnsigned = validity == OSStatus(errSecCSUnsigned)
        switch validity {
        case errSecSuccess:
            checks.append(VerificationCheck(title: "Signature integrity", detail: "Every file matches its signature. Nothing was modified after signing.", status: .pass))
        case OSStatus(errSecCSUnsigned):
            checks.append(VerificationCheck(title: "Signature integrity", detail: "The app is not signed, so its contents can't be verified.", status: .failure))
        default:
            let message = SecCopyErrorMessageString(validity, nil) as String? ?? "OSStatus \(validity)"
            checks.append(VerificationCheck(title: "Signature integrity", detail: "Validation failed: \(message). The app may have been modified or damaged.", status: .failure))
        }

        // 2. Signer, hardened runtime and entitlements.
        var info: [String: Any] = [:]
        var infoRef: CFDictionary?
        if SecCodeCopySigningInformation(staticCode, SecCSFlags(rawValue: kSecCSSigningInformation | kSecCSRequirementInformation), &infoRef) == errSecSuccess,
           let dictionary = infoRef as? [String: Any] {
            info = dictionary
        }
        let signing = ApplicationScanner.signingIdentity(for: path)
        let isApple = isApplePlatform(staticCode)
        let signerCheck: VerificationCheck
        switch signing.status {
        case .signed(let authority):
            let team = signing.teamID.map { " · Team \($0)" } ?? ""
            let kind = authority.hasPrefix("Developer ID") ? "Developer ID" : authority.contains("Mac App Store") || authority.hasPrefix("Apple Mac OS Application") ? "Mac App Store" : "Developer certificate"
            signerCheck = VerificationCheck(title: "Signed by", detail: "\(authority)\(team)",
                                            status: kind == "Developer certificate" && !isApple && !app.isAppStoreApp ? .warning : .pass)
        case .adHoc:
            signerCheck = VerificationCheck(title: "Signed by", detail: isApple ? "Apple (system software)" : "Ad-hoc signature only. There is no developer identity, so you can't tell who made it.",
                                            status: isApple ? .pass : .warning)
        case .unsigned:
            signerCheck = VerificationCheck(title: "Signed by", detail: "Not signed.", status: .failure)
        default:
            signerCheck = VerificationCheck(title: "Signed by", detail: signing.status.label, status: .info)
        }
        checks.append(signerCheck)

        let codeFlags = (info[kSecCodeInfoFlags as String] as? NSNumber)?.uint32Value ?? 0
        if !isUnsigned {
            let hardened = codeFlags & 0x10000 != 0 // kSecCodeSignatureRuntime
            checks.append(VerificationCheck(
                title: "Hardened runtime",
                detail: hardened ? "On. The app is protected against code injection."
                    : (isApple ? "Not required for Apple system software." : "Off. Apple requires this for notarized apps."),
                status: hardened || isApple ? .pass : .warning))
        }

        let entitlements = info[kSecCodeInfoEntitlementsDict as String] as? [String: Any] ?? [:]
        let found = riskyEntitlements.filter { (entitlements[$0.key] as? Bool) == true }
        if !found.isEmpty {
            checks.append(VerificationCheck(
                title: "Risky entitlements",
                detail: found.map { "\($0.key.replacingOccurrences(of: "com.apple.security.", with: "")) — \($0.meaning)" }.joined(separator: "\n"),
                status: .warning))
        } else if !entitlements.isEmpty {
            let sandboxed = (entitlements["com.apple.security.app-sandbox"] as? Bool) == true
            checks.append(VerificationCheck(title: "Entitlements",
                                            detail: sandboxed ? "App Sandbox is on. No risky entitlements." : "No risky entitlements.",
                                            status: .pass))
        }

        // 3. Gatekeeper and notarization (what macOS decides when you open the app).
        let gatekeeper = assessWithGatekeeper(path)
        checks.append(gatekeeper.check)
        if let notarization = gatekeeper.notarization { checks.append(notarization) }

        // 4. Quarantine flag (set on files downloaded from the internet).
        if hasQuarantineFlag(path) {
            checks.append(VerificationCheck(title: "Download flag", detail: "Marked as downloaded from the internet. macOS checks it the first time it opens.", status: .info))
        }

        // 5. Where it runs from, and which CPU it targets.
        if path.contains("/AppTranslocation/") || path.hasPrefix("/Volumes/") && !path.hasPrefix("/Volumes/Macintosh") {
            checks.append(VerificationCheck(title: "Location", detail: "Running from a disk image or temporary location. Move it to Applications before using it.", status: .warning))
        } else if path.contains("/Downloads/") {
            checks.append(VerificationCheck(title: "Location", detail: "Still in Downloads. Move it to Applications.", status: .info))
        }
        if !app.architectures.isEmpty {
            let native = app.architectures.contains(.arm64)
            let intelOnly = !native && app.architectures.contains(.x86_64)
            checks.append(VerificationCheck(
                title: "Architecture", detail: "\(app.architectureLabel)" + (intelOnly ? ". Intel only, so it runs through Rosetta on Apple Silicon." : ""),
                status: intelOnly ? .info : .pass))
        }

        let worst = checks.map(\.status).max() ?? .pass
        let verdict: VerificationVerdict = worst == .failure ? .problem : worst == .warning ? .caution : .trusted
        return AppVerification(path: path, checks: checks, verdict: verdict, duration: Date().timeIntervalSince(started), date: Date())
    }

    private static func isApplePlatform(_ code: SecStaticCode) -> Bool {
        var requirement: SecRequirement?
        guard SecRequirementCreateWithString("anchor apple" as CFString, SecCSFlags(), &requirement) == errSecSuccess, let requirement else { return false }
        return SecStaticCodeCheckValidity(code, SecCSFlags(), requirement) == errSecSuccess
    }

    private static func hasQuarantineFlag(_ path: String) -> Bool {
        getxattr(path, "com.apple.quarantine", nil, 0, 0, XATTR_NOFOLLOW) >= 0
    }

    /// Asks macOS's own policy engine (`spctl`) whether it would let this app open.
    private static func assessWithGatekeeper(_ path: String) -> (check: VerificationCheck, notarization: VerificationCheck?) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/spctl")
        process.arguments = ["--assess", "--type", "execute", "--verbose=4", path]
        let pipe = Pipe()
        process.standardError = pipe
        process.standardOutput = pipe
        do { try process.run() } catch {
            return (VerificationCheck(title: "Gatekeeper", detail: "Could not run the macOS security check.", status: .info), nil)
        }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        let output = String(decoding: data, as: UTF8.self)
        let source = output.components(separatedBy: "\n").first { $0.hasPrefix("source=") }?.dropFirst(7).trimmingCharacters(in: .whitespaces)

        if process.terminationStatus == 0 {
            let detail = "macOS will open this app" + (source.map { " (\($0))." } ?? ".")
            var notarization: VerificationCheck?
            if let source {
                if source.localizedCaseInsensitiveContains("Notarized") {
                    notarization = VerificationCheck(title: "Notarization", detail: "Apple scanned this app for malware and approved it.", status: .pass)
                } else if source.contains("Mac App Store") {
                    notarization = VerificationCheck(title: "Notarization", detail: "Reviewed by Apple through the Mac App Store.", status: .pass)
                } else if source.contains("Apple System") {
                    notarization = VerificationCheck(title: "Notarization", detail: "Apple system software.", status: .pass)
                } else if source.contains("Developer ID") {
                    notarization = VerificationCheck(title: "Notarization", detail: "Signed with Developer ID but not notarized. Older apps often are.", status: .warning)
                }
            }
            return (VerificationCheck(title: "Gatekeeper", detail: detail, status: .pass), notarization)
        }
        let reason = output.components(separatedBy: "\n").first { $0.contains(": rejected") || $0.contains("a sealed resource") || $0.contains("code object") }
        let detail = source == "no usable signature"
            ? "macOS would block this app: it has no usable signature."
            : "macOS would block this app" + (source.map { " (\($0))" } ?? "") + (reason.map { " — \($0.components(separatedBy: ": ").last ?? $0)" } ?? ".")
        let notarization = VerificationCheck(title: "Notarization", detail: "Not notarized by Apple.", status: .warning)
        return (VerificationCheck(title: "Gatekeeper", detail: detail, status: .failure), notarization)
    }
}

/// Runs verification in the background and keeps results while the app is open.
@MainActor
@Observable
final class VerificationStore {
    var results: [String: AppVerification] = [:]
    var running: Set<String> = []
    var progress: (done: Int, total: Int) = (0, 0)
    var isRunning: Bool { progress.total > 0 && progress.done < progress.total }
    private var task: Task<Void, Never>?

    func verifyAll(_ apps: [ApplicationInfo]) {
        task?.cancel()
        let queue = apps
        progress = (0, queue.count)
        task = Task { [weak self] in
            await withTaskGroup(of: (String, AppVerification)?.self) { group in
                var iterator = queue.makeIterator()
                var active = 0
                func addNext() {
                    guard let app = iterator.next() else { return }
                    active += 1
                    group.addTask {
                        if Task.isCancelled { return nil }
                        await MainActor.run { _ = self?.running.insert(app.path) }
                        let result = await Task.detached(priority: .utility) { AppVerifier.verify(app) }.value
                        return (app.path, result)
                    }
                }
                for _ in 0..<min(3, queue.count) { addNext() }
                while let finished = await group.next() {
                    active -= 1
                    guard let self else { return }
                    if let (path, result) = finished {
                        self.results[path] = result
                        self.running.remove(path)
                    }
                    self.progress.done += 1
                    if !Task.isCancelled { addNext() }
                }
            }
            self?.running.removeAll()
            if self?.task?.isCancelled == true { self?.progress = (0, 0) }
        }
    }

    func verify(_ app: ApplicationInfo) {
        guard !running.contains(app.path) else { return }
        running.insert(app.path)
        Task {
            let result = await Task.detached(priority: .userInitiated) { AppVerifier.verify(app) }.value
            results[app.path] = result
            running.remove(app.path)
        }
    }

    func cancel() {
        task?.cancel()
        task = nil
        running.removeAll()
        progress = (0, 0)
    }

    func forget(paths: Set<String>) {
        for path in paths { results[path] = nil }
    }
}
