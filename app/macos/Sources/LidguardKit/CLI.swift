import Foundation

/// The commands the app runs, as argv arrays. No shell and no string building: the only variable arguments are a
/// length, a fan speed and threshold pairs, each checked against a closed pattern here before any call
/// (lidguard-menubar.md, "The commands it runs").
public enum Argv {
    public enum Invalid: Error, Equatable { case argument(String) }

    public static let status = ["status", "--json"]
    public static let off = ["off"]
    public static let version = ["version"]
    public static let repair = ["repair"]
    public static let uninstall = ["uninstall"]
    public static let fanAuto = ["fan", "auto"]

    public static func on(_ length: Length) -> [String] {
        switch length {
        case .untilOff: return ["on"]
        case .hours(let h): return ["on", "\(h)h"]
        }
    }

    /// `lidguard on 90m` for a length in minutes from Settings' default length.
    public static func on(minutes: Int) throws -> [String] {
        guard (1...1440).contains(minutes) else { throw Invalid.argument("\(minutes)") }
        return minutes % 60 == 0 ? ["on", "\(minutes / 60)h"] : ["on", "\(minutes)m"]
    }

    /// `lidguard fan RPM`: a whole number of at most five digits (the contract's usage rule).
    public static func fan(rpm: Int) throws -> [String] {
        guard (0...99_999).contains(rpm) else { throw Invalid.argument("\(rpm)") }
        return ["fan", "\(rpm)"]
    }

    public static func history(since: String, step: String) throws -> [String] {
        guard since.range(of: #"^[0-9]{1,5}[mhd]$"#, options: .regularExpression) != nil else { throw Invalid.argument(since) }
        guard ["raw", "1m", "5m", "15m", "1h"].contains(step) else { throw Invalid.argument(step) }
        return ["history", "--json", "--since", since, "--step", step]
    }

    /// `lidguard config`: the settings in force.
    public static let configShow = ["config"]

    /// `lidguard config KEY VALUE`: one setting, a key of capitals and underscores and a whole number of at most five
    /// digits (the CLI's and the guard's own shape check). The guard checks the key and the range.
    public static func config(_ key: String, _ value: Int) throws -> [String] {
        guard key.range(of: #"^[A-Z_]{1,40}$"#, options: .regularExpression) != nil else { throw Invalid.argument(key) }
        guard (0...99_999).contains(value) else { throw Invalid.argument("\(value)") }
        return ["config", key, "\(value)"]
    }

    /// Several settings, one `lidguard config KEY VALUE` call each (1 to 20), in an order the guard accepts one at a
    /// time: the hot mark moves before the warm mark when it rises and after it when it falls, so the warm mark stays
    /// below the hot one at every step.
    public static func configSet(_ pairs: [(String, Int)], hotNow: Int? = nil) throws -> [[String]] {
        guard (1...20).contains(pairs.count) else { throw Invalid.argument("\(pairs.count) pairs") }
        var sorted = pairs.sorted { $0.0 < $1.0 }
        if let hot = sorted.firstIndex(where: { $0.0 == "BATTERY_HOT_C" }), let warm = sorted.firstIndex(where: { $0.0 == "BATTERY_WARM_C" }),
           let now = hotNow, sorted[hot].1 < now, hot < warm {
            sorted.swapAt(hot, warm)
        }
        return try sorted.map { try config($0.0, $0.1) }
    }

    /// Fan control on or off: `lidguard config FAN_CONTROL 1|0`.
    public static func fanControl(_ on: Bool) -> [String] { ["config", "FAN_CONTROL", on ? "1" : "0"] }

    public static func install(passwordless: Bool) -> [String] { passwordless ? ["install", "--passwordless"] : ["install"] }

    public static func passwordless(_ on: Bool) -> [String] { ["passwordless", on ? "on" : "off"] }
}

/// Where the CLI is. A GUI app does not inherit the shell's PATH, so it looks in a fixed list, or at the path set in
/// Settings, and accepts only an absolute path of `[A-Za-z0-9/._-]` to an executable regular file.
public enum CLILocation {
    public static let candidates = ["/opt/homebrew/bin/lidguard", "/usr/local/bin/lidguard"]

    public static func acceptable(_ path: String) -> Bool {
        guard path.hasPrefix("/"), path.range(of: #"^[A-Za-z0-9/._-]+$"#, options: .regularExpression) != nil,
              !path.contains("/../") else { return false }
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isDir), !isDir.boolValue else { return false }
        return FileManager.default.isExecutableFile(atPath: path)
    }

    public static func find(custom: String?) -> String? {
        if let custom, !custom.isEmpty { return acceptable(custom) ? custom : nil }
        return candidates.first(where: acceptable)
    }

    /// `lidguard 0.2.0` to `0.2.0`; nil for anything else.
    public static func parseVersion(_ output: String) -> String? {
        let line = output.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let r = line.range(of: #"^lidguard ([0-9]+\.[0-9]+\.[0-9]+)$"#, options: .regularExpression) else { return nil }
        return String(line[r].dropFirst("lidguard ".count))
    }

    /// The CLI release this app's contract needs (`status --json`, `history --json`, `fan`).
    public static let minimumVersion = "0.2.0"

    public static func atLeast(_ v: String, _ minimum: String) -> Bool {
        let a = v.split(separator: ".").compactMap { Int($0) }, b = minimum.split(separator: ".").compactMap { Int($0) }
        for i in 0..<3 {
            let x = i < a.count ? a[i] : 0, y = i < b.count ? b[i] : 0
            if x != y { return x > y }
        }
        return true
    }
}

public struct CLIResult: Sendable, Equatable {
    public var stdout: Data
    public var stderr: String
    public var exit: Int32
    public var timedOut: Bool

    public var stdoutText: String { String(decoding: stdout, as: UTF8.self) }

    /// sudo said a password is required: passwordless is on in the status but `sudo -n` did not take it.
    public var passwordRequired: Bool {
        stderr.contains("a password is required") || stderr.contains("a terminal is required")
            || stderr.contains("askpass")
    }

    public init(stdout: Data, stderr: String, exit: Int32, timedOut: Bool) {
        self.stdout = stdout
        self.stderr = stderr
        self.exit = exit
        self.timedOut = timedOut
    }
}

/// Runs a fixed executable with a fixed argv, a clean environment and a timeout.
public enum ProcessRunner {
    public static let environment: [String: String] = {
        let env = ProcessInfo.processInfo.environment
        var clean = ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin"]
        for key in ["HOME", "USER", "LOGNAME", "TMPDIR"] { clean[key] = env[key] }
        return clean
    }()

    public static func run(_ executable: String, _ arguments: [String], timeout: TimeInterval) async -> CLIResult {
        await withCheckedContinuation { (cont: CheckedContinuation<CLIResult, Never>) in
            let p = Process()
            p.executableURL = URL(fileURLWithPath: executable)
            p.arguments = arguments
            p.environment = environment
            p.standardInput = FileHandle.nullDevice
            let out = Pipe(), err = Pipe()
            p.standardOutput = out
            p.standardError = err
            let box = OutputBox()
            out.fileHandleForReading.readabilityHandler = { h in box.appendOut(h.availableData) }
            err.fileHandleForReading.readabilityHandler = { h in box.appendErr(h.availableData) }
            let timer = DispatchWorkItem {
                if p.isRunning {
                    box.markTimedOut()
                    p.terminate()
                }
            }
            p.terminationHandler = { proc in
                timer.cancel()
                out.fileHandleForReading.readabilityHandler = nil
                err.fileHandleForReading.readabilityHandler = nil
                box.appendOut(out.fileHandleForReading.readDataToEndOfFile())
                box.appendErr(err.fileHandleForReading.readDataToEndOfFile())
                cont.resume(returning: box.result(exit: proc.terminationStatus))
            }
            do {
                try p.run()
                DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: timer)
            } catch {
                cont.resume(returning: CLIResult(stdout: Data(), stderr: "\(error.localizedDescription)", exit: 127, timedOut: false))
            }
        }
    }
}

final class OutputBox: @unchecked Sendable {
    private let lock = NSLock()
    private var out = Data(), err = Data(), timedOut = false
    func appendOut(_ d: Data) { lock.lock(); out.append(d); lock.unlock() }
    func appendErr(_ d: Data) { lock.lock(); err.append(d); lock.unlock() }
    func markTimedOut() { lock.lock(); timedOut = true; lock.unlock() }
    func result(exit: Int32) -> CLIResult {
        lock.lock(); defer { lock.unlock() }
        return CLIResult(stdout: out, stderr: String(decoding: err, as: UTF8.self), exit: exit, timedOut: timedOut)
    }
}

/// The system's administrator dialog, the fallback when passwordless is off and the one prompt that installs the
/// guard or turns passwordless on. The script is a constant; the command travels as argv items, each through `quoted
/// form of`, never written into the script's text. The app never sees the password.
public enum AdminDialog {
    public static let script = """
    on run argv
        set cmd to ""
        repeat with a in argv
            set cmd to cmd & quoted form of (a as text) & " "
        end repeat
        do shell script cmd with administrator privileges
    end run
    """

    /// osascript's argv for running `cli args...` as root.
    public static func osascriptArguments(cli: String, _ args: [String]) -> [String] {
        ["-e", script, cli] + args
    }

    /// The user dismissed the dialog (osascript's error -128).
    public static func cancelled(_ r: CLIResult) -> Bool { r.stderr.contains("-128") }

    public static func run(cli: String, _ args: [String], timeout: TimeInterval = 300) async -> CLIResult {
        await ProcessRunner.run("/usr/bin/osascript", osascriptArguments(cli: cli, args), timeout: timeout)
    }
}
