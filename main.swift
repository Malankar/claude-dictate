// ClaudeDictate: a menu-bar helper for push-to-talk dictation.
//
// It keeps one unmodified `claude` (Claude Code) session alive in a hidden
// pseudo-terminal with voice dictation in tap mode. Holding the Fn key
// sends Space (start recording); releasing it sends Space again (stop). Claude
// Code submits the transcript, a UserPromptSubmit hook saves it to a file and
// blocks the prompt (so the model is never called), and this helper pastes the
// text at the cursor of whichever app is in front.

import AppKit
import AVFoundation
import Carbon.HIToolbox
import CoreAudio
import ServiceManagement

// MARK: - Configuration

/// The push-to-talk key is Fn (Globe), held on its own.
let hotKeyLabel = "Fn"
/// Fn must be held alone this long before recording starts, so that
/// combinations such as Fn+Arrow or Fn+F5 do not start a dictation.
let fnHoldDelay: TimeInterval = 0.2

let fm = FileManager.default
let dataDir: URL = {
    if let override = ProcessInfo.processInfo.environment["CLAUDE_DICTATE_HOME"], !override.isEmpty {
        return URL(fileURLWithPath: override)
    }
    return fm.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/ClaudeDictate")
}()
let sessionDir = dataDir.appendingPathComponent("session")
let transcriptURL = dataDir.appendingPathComponent("transcript.txt")
let settingsURL = dataDir.appendingPathComponent("settings.json")
let logURL = dataDir.appendingPathComponent("helper.log")

/// Appends one line to the helper log. Transcripts are never logged.
func log(_ message: String) {
    let line = "\(ISO8601DateFormatter().string(from: Date())) \(message)\n"
    FileHandle.standardError.write(line.data(using: .utf8)!)
    if let handle = try? FileHandle(forWritingTo: logURL) {
        handle.seekToEndOfFile()
        handle.write(line.data(using: .utf8)!)
        try? handle.close()
    } else {
        try? line.data(using: .utf8)!.write(to: logURL)
    }
}

// MARK: - Hidden Claude Code session

enum SessionState: Equatable {
    case stopped
    case starting
    case notInstalled
    case notSignedIn(String)
    case needsTrust
    case ready
    case recording
    case transcribing
    case failed(String)
}

final class ClaudeSession {
    private(set) var state: SessionState = .stopped {
        didSet {
            guard state != oldValue else { return }
            log("state: \(state)")
            onState?(state)
        }
    }
    /// Called on the main queue whenever the state changes.
    var onState: ((SessionState) -> Void)?
    /// Called on the main queue with the transcript, or nil when nothing was captured.
    var onTranscript: ((String?) -> Void)?
    /// Called on the main queue with a problem the user should know about.
    var onNotice: ((String) -> Void)?

    private var generation = 0
    private let voiceEnabled: Bool
    private var master: Int32 = -1
    private var pid: pid_t = 0
    private var readSource: DispatchSourceRead?
    private var screen = Data()
    private var lastOutput = Date()
    private var startedAt = Date()
    private var startTimer: Timer?
    private var pollTimer: Timer?
    private var answeredImports = false
    private var reachedReady = false
    private var stopping = false
    private var recordingStartedAt = Date()

    private static let ansi = try! NSRegularExpression(
        pattern: "\u{1B}\\[[0-9;?<>=]*[ -/]*[@-~]|\u{1B}\\][^\u{07}\u{1B}]*(?:\u{07}|\u{1B}\\\\)|\u{1B}[()][0-9A-B]|\u{1B}[=>78]")

    init(voiceEnabled: Bool) {
        self.voiceEnabled = voiceEnabled
    }

    // MARK: Lifecycle

    func start() {
        terminateProcess()
        stopping = false
        reachedReady = false
        answeredImports = false
        screen.removeAll()
        do {
            try prepareFiles()
        } catch {
            state = .failed("Cannot write to \(dataDir.path)")
            return
        }
        generation += 1
        let current = generation
        state = .starting
        // The setup checks run other programs, so they stay off the main thread.
        DispatchQueue.global().async {
            let result = Self.preflight()
            DispatchQueue.main.async {
                guard current == self.generation, self.state == .starting else { return }
                switch result {
                case .notInstalled:
                    self.state = .notInstalled
                case .notSignedIn(let reason):
                    self.state = .notSignedIn(reason)
                case .ok(let claude):
                    self.spawn(claude)
                    guard self.pid > 0 else { return }
                    self.startedAt = Date()
                    self.lastOutput = Date()
                    self.watchStartup()
                }
            }
        }
    }

    func stop() {
        stopping = true
        generation += 1
        terminateProcess()
        state = .stopped
    }

    /// Answers "Yes, I trust this folder" for the helper's own session folder.
    func approveTrust() {
        guard state == .needsTrust else { return }
        write("\u{1B}[B")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
            self.write("\r")
            self.screen.removeAll()
            self.startedAt = Date()
            self.lastOutput = Date()
            self.state = .starting
            self.watchStartup()
        }
    }

    private func prepareFiles() throws {
        try fm.createDirectory(at: sessionDir, withIntermediateDirectories: true)
        // The hook saves the hook input (JSON with the prompt) and always exits 2,
        // which blocks the prompt so it is never sent to a model.
        let hook = "/bin/cat > \"$DICTATION_OUT.tmp\" && /bin/mv \"$DICTATION_OUT.tmp\" \"$DICTATION_OUT\"; "
            + "echo 'dictation captured' >&2; exit 2"
        let settings: [String: Any] = [
            "voice": ["enabled": voiceEnabled, "mode": "tap", "autoSubmit": true],
            "hooks": ["UserPromptSubmit": [["hooks": [["type": "command", "command": hook]]]]],
        ]
        let data = try JSONSerialization.data(withJSONObject: settings, options: [.prettyPrinted])
        try data.write(to: settingsURL)
        try? fm.removeItem(at: transcriptURL)
    }

    private enum Preflight {
        case ok(String)
        case notInstalled
        case notSignedIn(String)
    }

    /// Checks that Claude Code is installed and signed in with a Claude subscription.
    private static func preflight() -> Preflight {
        guard let claude = findClaude() else { return .notInstalled }
        guard let output = runTool(claude, ["auth", "status", "--json"], timeout: 20),
              let start = output.firstIndex(of: "{"),
              let json = try? JSONSerialization.jsonObject(with: Data(output[start...].utf8)) as? [String: Any],
              let loggedIn = json["loggedIn"] as? Bool
        else {
            return .ok(claude)  // No clear answer: let the session try anyway.
        }
        if !loggedIn { return .notSignedIn("Claude Code is not signed in.") }
        if let method = json["authMethod"] as? String, method != "claude.ai" {
            return .notSignedIn("Claude Code is signed in with \"\(method)\", but voice dictation needs a Claude subscription sign-in.")
        }
        return .ok(claude)
    }

    private static func findClaude() -> String? {
        let dirs = (childEnvironment(extraPath: nil)["PATH"] ?? "").split(separator: ":").map(String.init)
        if let found = dirs.map({ "\($0)/claude" }).first(where: { fm.isExecutableFile(atPath: $0) }) {
            return found
        }
        // The login shell also knows about installs under nvm, asdf and similar tools.
        let shell = ProcessInfo.processInfo.environment["SHELL"] ?? "/bin/zsh"
        let answer = runTool(shell, ["-lic", "command -v claude"], timeout: 8) ?? ""
        return answer.split(separator: "\n").map(String.init).last { $0.hasPrefix("/") && fm.isExecutableFile(atPath: $0) }
    }

    /// The environment for child programs: this app's own, without the variables
    /// of a surrounding Claude Code session, and with the usual install folders on PATH.
    private static func childEnvironment(extraPath: String?) -> [String: String] {
        var env = ProcessInfo.processInfo.environment.filter { key, _ in
            !(key.hasPrefix("CLAUDECODE") || key.hasPrefix("CLAUDE_CODE_") || key.hasPrefix("CLAUDE_AGENT_"))
        }
        let home = fm.homeDirectoryForCurrentUser.path
        let usual = "\(home)/.local/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
        env["PATH"] = [extraPath, env["PATH"], usual].compactMap { $0 }.joined(separator: ":")
        if env["LANG"] == nil { env["LANG"] = "en_US.UTF-8" }
        return env
    }

    /// Runs a command and returns what it printed, or nil if it could not start.
    private static func runTool(_ path: String, _ arguments: [String], timeout: TimeInterval) -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        process.environment = childEnvironment(extraPath: URL(fileURLWithPath: path).deletingLastPathComponent().path)
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
        do { try process.run() } catch { return nil }
        let deadline = DispatchWorkItem { if process.isRunning { process.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: deadline)
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        deadline.cancel()
        return String(decoding: data, as: UTF8.self)
    }

    private func spawn(_ claude: String) {
        // Only the helper's own settings are loaded: no user hooks, plugins or MCP servers.
        // `--tools ""` gives the session no tools, so even if a prompt ever got past the
        // hook, Claude could only reply with text and could not touch files or run commands.
        let args = [claude, "--settings", settingsURL.path, "--setting-sources", "project",
                    "--strict-mcp-config", "--tools", ""]

        var env = Self.childEnvironment(extraPath: URL(fileURLWithPath: claude).deletingLastPathComponent().path)
        env["TERM"] = "xterm-256color"
        env["DICTATION_OUT"] = transcriptURL.path

        // Everything the child needs is allocated before forking.
        let argv = UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>.allocate(capacity: args.count + 1)
        for (index, arg) in args.enumerated() { argv[index] = strdup(arg) }
        argv[args.count] = nil
        let envPairs = env.map { "\($0.key)=\($0.value)" }
        let envp = UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>.allocate(capacity: envPairs.count + 1)
        for (index, pair) in envPairs.enumerated() { envp[index] = strdup(pair) }
        envp[envPairs.count] = nil
        let exe = strdup(claude)
        let cwd = strdup(sessionDir.path)

        var fd: Int32 = -1
        var size = winsize(ws_row: 30, ws_col: 110, ws_xpixel: 0, ws_ypixel: 0)
        let child = forkpty(&fd, nil, nil, &size)
        if child == 0 {
            _ = chdir(cwd)
            execve(exe, argv, envp)
            _exit(127)
        }
        guard child > 0 else {
            state = .failed("Could not start a pseudo-terminal")
            return
        }
        pid = child
        master = fd
        _ = fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK)

        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: .main)
        source.setEventHandler { [weak self] in self?.drain() }
        source.setCancelHandler { close(fd) }
        source.resume()
        readSource = source
        log("started claude pid \(child)")
    }

    private func terminateProcess() {
        startTimer?.invalidate()
        pollTimer?.invalidate()
        readSource?.cancel()
        readSource = nil
        master = -1
        let child = pid
        pid = 0
        if child > 0 {
            kill(child, SIGTERM)
            DispatchQueue.global().async {
                var status: Int32 = 0
                waitpid(child, &status, 0)
            }
        }
    }

    // MARK: Terminal input and output

    private func write(_ text: String) {
        guard master >= 0 else { return }
        let bytes = Array(text.utf8)
        _ = Darwin.write(master, bytes, bytes.count)
    }

    private func drain() {
        var buffer = [UInt8](repeating: 0, count: 65536)
        while master >= 0 {
            let count = read(master, &buffer, buffer.count)
            if count > 0 {
                screen.append(contentsOf: buffer[0..<count])
                if screen.count > 24000 { screen.removeFirst(screen.count - 24000) }
                lastOutput = Date()
            } else if count < 0 && (errno == EAGAIN || errno == EINTR) {
                return
            } else {
                processExited()
                return
            }
        }
    }

    private func processExited() {
        log("claude session ended")
        let shouldRestart = reachedReady && !stopping
        terminateProcess()
        state = .stopped
        if shouldRestart {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { self.start() }
        }
    }

    /// Recent terminal output with escape codes and whitespace removed, lowercased.
    private func screenText() -> String {
        let raw = String(decoding: screen, as: UTF8.self)
        let range = NSRange(raw.startIndex..., in: raw)
        let plain = Self.ansi.stringByReplacingMatches(in: raw, range: range, withTemplate: "")
        return plain.filter { !$0.isWhitespace }.lowercased()
    }

    private func watchStartup() {
        startTimer?.invalidate()
        startTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] timer in
            guard let self, self.state == .starting else {
                timer.invalidate()
                return
            }
            let text = self.screenText()
            let elapsed = Date().timeIntervalSince(self.startedAt)
            let quiet = Date().timeIntervalSince(self.lastOutput)
            if text.contains("externalimports") && !self.answeredImports {
                // Default answer of that dialog: "No, disable external imports".
                self.answeredImports = true
                self.write("\r")
                self.screen.removeAll()
            } else if text.contains("itrustthisfolder") {
                timer.invalidate()
                self.state = .needsTrust
            } else if elapsed > 2.5 && quiet > 2 && text.contains("❯") {
                timer.invalidate()
                self.reachedReady = true
                self.state = .ready
            } else if elapsed > 60 {
                timer.invalidate()
                log("startup timed out; screen tail: \(String(text.suffix(300)))")
                self.state = .failed("Claude Code did not become ready")
            }
        }
    }

    // MARK: Dictation

    /// Hotkey pressed: clear the prompt and tap Space to start recording.
    func beginRecording() {
        if state == .stopped || state != .ready {
            if state == .stopped { start() }
            return
        }
        try? fm.removeItem(at: transcriptURL)
        write("\u{15}")
        state = .recording
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
            self.recordingStartedAt = Date()
            self.write(" ")
        }
    }

    /// Hotkey released: tap Space again to stop, then wait for the transcript.
    func endRecording() {
        guard state == .recording else { return }
        state = .transcribing
        // Two taps closer than half a second might not register as start and stop.
        let wait = max(0.15, 0.6 - Date().timeIntervalSince(recordingStartedAt))
        DispatchQueue.main.asyncAfter(deadline: .now() + wait) {
            self.write(" ")
            self.awaitTranscript(enterFallback: 3, timeout: 8)
        }
    }

    /// Types text in place of speech. Used by the self-test only.
    func submitTyped(_ text: String) {
        guard state == .ready else { return }
        try? fm.removeItem(at: transcriptURL)
        write("\u{15}")
        state = .transcribing
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { self.write(text) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
            self.write("\r")
            self.awaitTranscript(enterFallback: nil, timeout: 10)
        }
    }

    private func awaitTranscript(enterFallback: TimeInterval?, timeout: TimeInterval) {
        let started = Date()
        var sentEnter = false
        pollTimer?.invalidate()
        pollTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] timer in
            guard let self, self.state == .transcribing else {
                timer.invalidate()
                return
            }
            let elapsed = Date().timeIntervalSince(started)
            if let data = try? Data(contentsOf: transcriptURL) {
                timer.invalidate()
                try? fm.removeItem(at: transcriptURL)
                let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
                let text = ((json?["prompt"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                log("captured \(text.count) characters after \(String(format: "%.1f", elapsed))s")
                self.onTranscript?(text.isEmpty ? nil : text)
                self.finishDictation()
            } else if let fallback = enterFallback, !sentEnter, elapsed > fallback {
                // autoSubmit only fires for three or more words, so press Enter for shorter ones.
                sentEnter = true
                self.write("\r")
            } else if elapsed > timeout {
                timer.invalidate()
                let text = self.screenText()
                log("no transcript captured")
                if text.contains("disabledbyyourorganization") {
                    self.onNotice?("Voice is disabled by your organization's policy")
                } else {
                    self.onTranscript?(nil)
                }
                self.finishDictation()
            }
        }
    }

    /// Claude Code puts a blocked prompt back into the input box, so clear it.
    /// It is cleared twice because the prompt can come back a little late.
    private func finishDictation() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
            self.write("\u{15}\u{15}\u{15}")
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
            self.write("\u{15}\u{15}\u{15}")
            if self.state == .transcribing { self.state = .ready }
        }
    }
}

// MARK: - Microphone choice

/// Claude Code has no setting for the microphone: it records from the Mac's
/// default input device. So choosing a microphone here changes that default,
/// exactly like System Settings → Sound → Input does.
enum AudioInputs {
    struct Device {
        let id: AudioObjectID
        let name: String
    }

    private static let system = AudioObjectID(kAudioObjectSystemObject)

    private static func address(_ selector: AudioObjectPropertySelector,
                                _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal)
        -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    /// Every device that can record, in the order macOS lists them.
    static func all() -> [Device] {
        var addr = address(kAudioHardwarePropertyDevices)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &addr, 0, nil, &size) == noErr else { return [] }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(system, &addr, 0, nil, &size, &ids) == noErr else { return [] }
        return ids.filter(hasInput).map { Device(id: $0, name: name(of: $0)) }
    }

    private static func hasInput(_ id: AudioObjectID) -> Bool {
        var addr = address(kAudioDevicePropertyStreamConfiguration, kAudioObjectPropertyScopeInput)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(id, &addr, 0, nil, &size) == noErr, size > 0 else { return false }
        let raw = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: MemoryLayout<AudioBufferList>.alignment)
        defer { raw.deallocate() }
        guard AudioObjectGetPropertyData(id, &addr, 0, nil, &size, raw) == noErr else { return false }
        let buffers = UnsafeMutableAudioBufferListPointer(raw.assumingMemoryBound(to: AudioBufferList.self))
        return buffers.contains { $0.mNumberChannels > 0 }
    }

    private static func name(of id: AudioObjectID) -> String {
        var addr = address(kAudioObjectPropertyName)
        var name: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(id, &addr, 0, nil, &size, &name) == noErr, let name else {
            return "Unknown microphone"
        }
        return name.takeRetainedValue() as String
    }

    static func defaultID() -> AudioObjectID {
        var addr = address(kAudioHardwarePropertyDefaultInputDevice)
        var id = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        _ = AudioObjectGetPropertyData(system, &addr, 0, nil, &size, &id)
        return id
    }

    @discardableResult
    static func setDefault(_ id: AudioObjectID) -> Bool {
        var addr = address(kAudioHardwarePropertyDefaultInputDevice)
        var value = id
        let status = AudioObjectSetPropertyData(system, &addr, 0, nil, UInt32(MemoryLayout<AudioObjectID>.size), &value)
        return status == noErr
    }

    /// Calls `handler` on the main queue when the default input changes, from
    /// this menu, System Settings, or macOS switching to a headset on its own.
    static func onDefaultChange(_ handler: @escaping () -> Void) {
        var addr = address(kAudioHardwarePropertyDefaultInputDevice)
        AudioObjectAddPropertyListenerBlock(system, &addr, .main) { _, _ in handler() }
    }
}

// MARK: - Updates

/// Asks GitHub for the newest release.
enum Updates {
    static let latestAPI = URL(string: "https://api.github.com/repos/Malankar/claude-dictate/releases/latest")!
    /// Downloads are only taken from this project's own release files.
    static let releaseDownloads = "https://github.com/Malankar/claude-dictate/releases/download/"
    static var currentVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    }

    struct Release {
        let version: String
        let page: URL
        /// The release's ClaudeDictate.dmg, when it has one.
        let dmg: URL?
    }

    /// Calls `done` on the main queue.
    static func fetchLatest(_ done: @escaping (Result<Release, Error>) -> Void) {
        var request = URLRequest(url: latestAPI, timeoutInterval: 15)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        URLSession.shared.dataTask(with: request) { data, response, error in
            let result: Result<Release, Error>
            if let error {
                result = .failure(error)
            } else if let data, (response as? HTTPURLResponse)?.statusCode == 200,
                      let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let tag = json["tag_name"] as? String,
                      let page = (json["html_url"] as? String).flatMap(URL.init(string:)) {
                let assets = json["assets"] as? [[String: Any]] ?? []
                let link = assets.first { $0["name"] as? String == "ClaudeDictate.dmg" }?["browser_download_url"] as? String
                let dmg = link.flatMap { $0.hasPrefix(releaseDownloads) ? URL(string: $0) : nil }
                result = .success(Release(version: tag.hasPrefix("v") ? String(tag.dropFirst()) : tag,
                                          page: page, dmg: dmg))
            } else {
                let code = (response as? HTTPURLResponse)?.statusCode ?? 0
                result = .failure(NSError(domain: "ClaudeDictate", code: code, userInfo: [
                    NSLocalizedDescriptionKey: "GitHub answered with status \(code)."]))
            }
            DispatchQueue.main.async { done(result) }
        }.resume()
    }

    /// Compares versions such as "0.10.0" and "0.4.0" number by number.
    static func isNewer(_ candidate: String, than current: String) -> Bool {
        let a = candidate.split(separator: ".").map { Int($0) ?? 0 }
        let b = current.split(separator: ".").map { Int($0) ?? 0 }
        for index in 0..<max(a.count, b.count) {
            let x = index < a.count ? a[index] : 0
            let y = index < b.count ? b[index] : 0
            if x != y { return x > y }
        }
        return false
    }
}

/// Downloads a newer release in the background and keeps a checked copy of
/// the app ready, so "Restart to Update" only has to swap the app and reopen it.
final class Updater {
    let folder = dataDir.appendingPathComponent("updates")
    var stagedApp: URL { folder.appendingPathComponent("ClaudeDictate.app") }
    private(set) var staged: Updates.Release?
    private(set) var busy = false

    /// This app's designated requirement when it is signed with the maintainer's
    /// certificate, for example `identifier "…" and certificate leaf = H"…"`.
    /// An update must meet it, so only builds signed with the same key install,
    /// and macOS keeps this app's permissions. Nil for ad-hoc builds.
    static let signingRequirement: String? = {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
        process.arguments = ["-d", "-r-", Bundle.main.bundlePath]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        guard (try? process.run()) != nil else { return nil }
        let output = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        guard let line = output.split(separator: "\n").first(where: { $0.hasPrefix("designated => ") }),
              line.contains("certificate leaf") else { return nil }
        return String(line.dropFirst("designated => ".count))
    }()

    /// The app replaces itself only when it is signed with the maintainer's
    /// certificate (so it can insist on the same signature), and only where the
    /// user may write, for example /Applications, not from the disk image.
    static var canInstall: Bool {
        let bundle = Bundle.main.bundleURL
        return signingRequirement != nil && bundle.pathExtension == "app"
            && fm.isWritableFile(atPath: bundle.deletingLastPathComponent().path)
            && fm.isWritableFile(atPath: bundle.path)
    }

    /// Calls `done` on the main queue with nil on success, or the reason it failed.
    func prepare(_ release: Updates.Release, done: @escaping (String?) -> Void) {
        guard !busy else { return }
        if staged?.version == release.version { done(nil); return }
        guard let dmg = release.dmg else { done("The release has no ClaudeDictate.dmg"); return }
        busy = true
        log("downloading update \(release.version)")
        URLSession.shared.downloadTask(with: dmg) { [self] file, response, error in
            var problem: String?
            if let error {
                problem = error.localizedDescription
            } else if let file, (response as? HTTPURLResponse)?.statusCode == 200 {
                problem = unpack(file, expecting: release.version)
            } else {
                problem = "Download failed with status \((response as? HTTPURLResponse)?.statusCode ?? 0)"
            }
            DispatchQueue.main.async {
                self.busy = false
                if problem == nil { self.staged = release }
                log(problem.map { "update not ready: \($0)" } ?? "update \(release.version) is ready")
                done(problem)
            }
        }.resume()
    }

    /// Copies the app out of the disk image and checks that it is the right app,
    /// the right version, and has an intact signature. Runs off the main thread.
    private func unpack(_ download: URL, expecting version: String) -> String? {
        let image = folder.appendingPathComponent("download.dmg")
        let mount = folder.appendingPathComponent("mount")
        try? fm.removeItem(at: stagedApp)
        try? fm.removeItem(at: image)
        do {
            try fm.createDirectory(at: mount, withIntermediateDirectories: true)
            try fm.moveItem(at: download, to: image)
        } catch {
            return "Could not save the download"
        }
        defer { try? fm.removeItem(at: image) }
        guard Self.run("/usr/bin/hdiutil", ["attach", image.path, "-nobrowse", "-readonly", "-noautoopen",
                                           "-mountpoint", mount.path]) else {
            return "Could not open the disk image"
        }
        let copied = Self.run("/usr/bin/ditto", [mount.appendingPathComponent("ClaudeDictate.app").path, stagedApp.path])
        _ = Self.run("/usr/bin/hdiutil", ["detach", mount.path, "-force"])
        guard copied else { return "Could not copy the app out of the disk image" }
        let bundle = Bundle(url: stagedApp)
        guard bundle?.bundleIdentifier == Bundle.main.bundleIdentifier else { return "The download is a different app" }
        guard bundle?.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String == version else {
            return "The download has the wrong version"
        }
        guard Self.run("/usr/bin/codesign", ["--verify", "--deep", "--strict", stagedApp.path]) else {
            try? fm.removeItem(at: stagedApp)
            return "The download's signature is broken"
        }
        guard let requirement = Self.signingRequirement,
              Self.run("/usr/bin/codesign", ["--verify", "--deep", "--strict", "-R=" + requirement, stagedApp.path]) else {
            try? fm.removeItem(at: stagedApp)
            return "The download is not signed with the same certificate as this app"
        }
        _ = Self.run("/usr/bin/xattr", ["-dr", "com.apple.quarantine", stagedApp.path])
        return nil
    }

    private static func run(_ tool: String, _ arguments: [String]) -> Bool {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return false }
        process.waitUntilExit()
        return process.terminationStatus == 0
    }

    /// The shell script that swaps the app once this copy has quit, then opens
    /// it. Arguments: this app's process ID, its path, the staged app, and the
    /// signing requirement the new copy must meet.
    ///
    /// The signature is checked again on the copy that is moved into place,
    /// because the staged app sat in a user-writable folder since it was checked.
    /// If anything fails, the old app stays (or is put back) and is reopened.
    static let installScript = """
        pid="$1"; target="$2"; staged="$3"; requirement="$4"
        while kill -0 "$pid" 2>/dev/null; do sleep 0.2; done
        rm -rf "$target.new" "$target.old"
        if /usr/bin/ditto "$staged" "$target.new" \\
           && /usr/bin/codesign --verify --deep --strict "-R=$requirement" "$target.new" \\
           && mv "$target" "$target.old"; then
          if mv "$target.new" "$target"; then
            rm -rf "$target.old"
          else
            mv "$target.old" "$target"
          fi
        fi
        rm -rf "$target.new" "$staged"
        /usr/bin/open "$target"
        """

    /// Starts the swap script and returns; the caller then quits the app.
    func install() -> Bool {
        guard staged != nil, fm.fileExists(atPath: stagedApp.path),
              let requirement = Self.signingRequirement else { return false }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", Self.installScript, "install-update",
                             String(ProcessInfo.processInfo.processIdentifier), Bundle.main.bundlePath, stagedApp.path,
                             requirement]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return false }
        log("installing update \(staged?.version ?? "?") and restarting")
        return true
    }
}

// MARK: - Self-test (no microphone, no menu-bar item)

func runSelfTest(approveTrust: Bool) -> Never {
    let phrases = ["self test one", "second phrase here"]
    var captured: [String?] = []
    let session = ClaudeSession(voiceEnabled: false)
    session.onTranscript = { text in
        print("captured: \(text ?? "<nothing>")")
        captured.append(text)
    }
    session.onState = { state in
        switch state {
        case .needsTrust:
            if approveTrust {
                session.approveTrust()
            } else {
                print("RESULT: trust dialog shown; rerun with --approve-trust")
                session.stop()
                exit(2)
            }
        case .ready:
            if captured.count < phrases.count {
                session.submitTyped(phrases[captured.count])
            } else {
                let passed = captured == phrases.map { Optional($0) }
                print(passed ? "RESULT: PASS" : "RESULT: FAIL")
                session.stop()
                exit(passed ? 0 : 1)
            }
        case .failed(let reason):
            print("RESULT: FAIL (\(reason))")
            exit(1)
        case .notInstalled:
            print("RESULT: FAIL (Claude Code is not installed)")
            exit(1)
        case .notSignedIn(let reason):
            print("RESULT: FAIL (\(reason))")
            exit(1)
        default:
            break
        }
    }
    session.start()
    DispatchQueue.main.asyncAfter(deadline: .now() + 90) {
        print("RESULT: FAIL (timed out)")
        session.stop()
        exit(1)
    }
    RunLoop.main.run()
    exit(1)
}

// MARK: - On-screen indicator

/// A small pill near the bottom of the screen that shows what the helper is
/// doing. It never takes keyboard focus, so the paste still goes to your app.
final class Overlay {
    private let panel: NSPanel
    private let dot = NSView()
    private let label = NSTextField(labelWithString: "")
    private var hideWork: DispatchWorkItem?

    init() {
        panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 240, height: 40),
                        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .statusBar
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]

        let background = NSView()
        background.wantsLayer = true
        background.layer?.backgroundColor = NSColor(calibratedWhite: 0.1, alpha: 0.92).cgColor
        background.layer?.cornerRadius = 20
        dot.wantsLayer = true
        dot.layer?.cornerRadius = 6
        dot.translatesAutoresizingMaskIntoConstraints = false
        label.font = .systemFont(ofSize: 14, weight: .semibold)
        label.textColor = .white
        let stack = NSStackView(views: [dot, label])
        stack.orientation = .horizontal
        stack.spacing = 9
        stack.alignment = .centerY
        stack.edgeInsets = NSEdgeInsets(top: 11, left: 16, bottom: 11, right: 18)
        stack.translatesAutoresizingMaskIntoConstraints = false
        background.addSubview(stack)
        NSLayoutConstraint.activate([
            dot.widthAnchor.constraint(equalToConstant: 12),
            dot.heightAnchor.constraint(equalToConstant: 12),
            stack.leadingAnchor.constraint(equalTo: background.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: background.trailingAnchor),
            stack.topAnchor.constraint(equalTo: background.topAnchor),
            stack.bottomAnchor.constraint(equalTo: background.bottomAnchor),
        ])
        panel.contentView = background
    }

    var contentView: NSView { panel.contentView! }

    func show(_ text: String, color: NSColor, pulse: Bool, hideAfter: TimeInterval? = nil) {
        hideWork?.cancel()
        label.stringValue = text
        dot.layer?.backgroundColor = color.cgColor
        dot.layer?.removeAllAnimations()
        if pulse {
            let animation = CABasicAnimation(keyPath: "opacity")
            animation.fromValue = 1
            animation.toValue = 0.25
            animation.duration = 0.6
            animation.autoreverses = true
            animation.repeatCount = .infinity
            dot.layer?.add(animation, forKey: "pulse")
        }
        let size = contentView.fittingSize
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main
        let area = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 800, height: 600)
        panel.setFrame(NSRect(x: area.midX - size.width / 2, y: area.minY + 90, width: size.width, height: size.height),
                       display: true)
        panel.orderFrontRegardless()
        if let hideAfter {
            let work = DispatchWorkItem { [weak self] in self?.panel.orderOut(nil) }
            hideWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + hideAfter, execute: work)
        }
    }

    func hide() {
        hideWork?.cancel()
        panel.orderOut(nil)
    }
}

/// The menu-bar picture for a state. Recording is drawn in solid red; the
/// other states are template images that follow the menu bar's own colour.
func statusImage(_ symbol: String, recording: Bool, description: String) -> NSImage? {
    let base = NSImage(systemSymbolName: symbol, accessibilityDescription: description)
    guard recording else {
        base?.isTemplate = true
        return base
    }
    let red = base?.withSymbolConfiguration(NSImage.SymbolConfiguration(paletteColors: [.systemRed]))
    red?.isTemplate = false
    return red
}

/// Writes pictures of the indicator and the icons to a folder, for checking the drawing.
func renderCheck(into folder: String) -> Never {
    func save(_ rep: NSBitmapImageRep?, _ name: String) {
        guard let data = rep?.representation(using: .png, properties: [:]) else { return }
        try? data.write(to: URL(fileURLWithPath: folder).appendingPathComponent(name))
    }
    func draw(_ image: NSImage?, _ name: String) {
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 88, pixelsHigh: 88, bitsPerSample: 8,
                                   samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                   colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        rep.size = NSSize(width: 44, height: 44)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSColor.white.setFill()
        NSRect(x: 0, y: 0, width: 44, height: 44).fill()
        image?.draw(in: NSRect(x: 11, y: 11, width: 22, height: 22))
        NSGraphicsContext.restoreGraphicsState()
        save(rep, name)
    }
    _ = NSApplication.shared
    draw(statusImage("mic", recording: false, description: ""), "icon-ready.png")
    draw(statusImage("mic.fill", recording: true, description: ""), "icon-recording.png")
    let overlay = Overlay()
    overlay.show("Recording… release \(hotKeyLabel) to stop", color: .systemRed, pulse: false)
    let view = overlay.contentView
    view.layoutSubtreeIfNeeded()
    let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)
    if let rep { view.cacheDisplay(in: view.bounds, to: rep) }
    save(rep, "overlay-recording.png")
    overlay.hide()
    print("overlay size: \(view.bounds.size)")
    exit(0)
}

// MARK: - Menu-bar app

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let overlay = Overlay()
    private var accessItem: NSMenuItem!
    private let session = ClaudeSession(voiceEnabled: true)
    private var statusItem: NSStatusItem!
    private let statusLine = NSMenuItem(title: "Starting…", action: nil, keyEquivalent: "")
    private let resultLine = NSMenuItem(title: "No dictation yet", action: nil, keyEquivalent: "")
    private var setupItem: NSMenuItem!
    private var loginItem: NSMenuItem!
    private var shownReadyHint = false
    private var alertedFor: SessionState?
    private var copyItem: NSMenuItem!
    private var lastTranscript = ""
    private var hotKeyRegistered = false
    private var fnDown = false
    private var pendingStart: DispatchWorkItem?
    private var monitors: [Any] = []
    private var trustTimer: Timer?
    private let micItem = NSMenuItem(title: "Microphone", action: nil, keyEquivalent: "")
    private let micMenu = NSMenu()
    /// The default input when the hidden session last started.
    private var sessionInput = AudioObjectID(kAudioObjectUnknown)
    private var restartWhenIdle = false
    private var inputChangeWork: DispatchWorkItem?
    private var updateItem: NSMenuItem!
    private var availableUpdate: Updates.Release?
    private var checkingForUpdates = false
    private var updateTimer: Timer?
    private let updater = Updater()

    func applicationDidFinishLaunching(_ notification: Notification) {
        quitOtherCopies()
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.delegate = self
        micMenu.autoenablesItems = false
        micItem.submenu = micMenu
        statusLine.isEnabled = false
        resultLine.isEnabled = false
        setupItem = NSMenuItem(title: "Finish setup…", action: #selector(showSetupHelp), keyEquivalent: "")
        setupItem.target = self
        setupItem.isHidden = true
        loginItem = NSMenuItem(title: "Start at login", action: #selector(toggleLoginItem), keyEquivalent: "")
        loginItem.target = self
        accessItem = NSMenuItem(title: "Open Accessibility settings…", action: #selector(openAccessibility), keyEquivalent: "")
        accessItem.target = self
        copyItem = NSMenuItem(title: "Copy last transcript", action: #selector(copyLast), keyEquivalent: "")
        copyItem.target = self
        copyItem.isEnabled = false
        let restart = NSMenuItem(title: "Restart Claude session", action: #selector(restartSession), keyEquivalent: "")
        restart.target = self
        updateItem = NSMenuItem(title: "Check for Updates…", action: #selector(checkForUpdates), keyEquivalent: "")
        updateItem.target = self
        let quit = NSMenuItem(title: "Quit ClaudeDictate", action: #selector(quit), keyEquivalent: "q")
        quit.target = self
        var items: [NSMenuItem] = [statusLine, resultLine, setupItem, accessItem]
        // With these Globe key settings, macOS also reacts when Fn is released.
        let fnUsage = UserDefaults(suiteName: "com.apple.HIToolbox")?.integer(forKey: "AppleFnUsageType") ?? 0
        if fnUsage == 1 || fnUsage == 2 {
            let tip = NSMenuItem(title: "Tip: set the Globe key to \"Do Nothing\" in Keyboard settings…",
                                 action: #selector(openKeyboardSettings), keyEquivalent: "")
            tip.target = self
            items.append(tip)
        }
        items += [.separator(), micItem, copyItem, restart, loginItem, updateItem, .separator(), quit]
        for item in items { menu.addItem(item) }
        statusItem.menu = menu

        session.onState = { [weak self] state in self?.render(state) }
        session.onTranscript = { [weak self] text in self?.deliver(text) }
        session.onNotice = { [weak self] message in
            self?.resultLine.title = "Last: \(message)"
            self?.overlay.show(message, color: .systemOrange, pulse: false, hideAfter: 4)
        }
        setUpLoginItem()
        refreshMicrophones()
        AudioInputs.onDefaultChange { [weak self] in self?.inputChanged() }
        // A quiet check soon after launch and then once a day; it only changes the menu.
        DispatchQueue.main.asyncAfter(deadline: .now() + 10) { [weak self] in self?.quietUpdateCheck() }
        updateTimer = Timer.scheduledTimer(withTimeInterval: 24 * 60 * 60, repeats: true) { [weak self] _ in
            self?.quietUpdateCheck()
        }

        AVCaptureDevice.requestAccess(for: .audio) { granted in log("microphone access granted: \(granted)") }
        let prompt = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        log("accessibility trusted: \(AXIsProcessTrustedWithOptions(prompt))")

        registerHotKey()
        render(.starting)
        session.start()
    }

    /// Only one copy may run, because copies share the session folder and the
    /// transcript file (two copies would paste every dictation twice). The newest
    /// copy wins, so opening a newly installed version replaces the old one.
    private func quitOtherCopies() {
        let me = ProcessInfo.processInfo.processIdentifier
        let others = NSRunningApplication.runningApplications(withBundleIdentifier: Bundle.main.bundleIdentifier ?? "")
            .filter { $0.processIdentifier != me }
        guard !others.isEmpty else { return }
        log("asking \(others.count) other running copy to quit")
        others.forEach { $0.terminate() }
        let deadline = Date().addingTimeInterval(3)
        while others.contains(where: { !$0.isTerminated }) && Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        }
        others.filter { !$0.isTerminated }.forEach { $0.forceTerminate() }
    }

    func applicationWillTerminate(_ notification: Notification) {
        session.stop()
    }

    // MARK: Hotkey

    /// Fn is a modifier key, so it can only be watched through global key
    /// monitors, and macOS delivers those only to apps with Accessibility access.
    private func registerHotKey() {
        if AXIsProcessTrusted() {
            installFnMonitors()
            return
        }
        log("waiting for Accessibility access before watching the Fn key")
        trustTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] timer in
            guard AXIsProcessTrusted() else { return }
            timer.invalidate()
            self?.installFnMonitors()
        }
    }

    private func installFnMonitors() {
        let flags = NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
            self?.flagsChanged(event)
        }
        // Any other key pressed while Fn is down means a shortcut, not a dictation.
        let keys = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] _ in
            self?.cancelPendingStart()
        }
        monitors = [flags, keys].compactMap { $0 }
        hotKeyRegistered = monitors.count == 2
        log("Fn key monitors installed: \(hotKeyRegistered)")
        shownReadyHint = false
        render(session.state)
    }

    private func flagsChanged(_ event: NSEvent) {
        let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let down = modifiers.contains(.function)
        let alone = modifiers.subtracting([.function, .capsLock, .numericPad]).isEmpty
        if down && !fnDown && alone && event.keyCode == UInt16(kVK_Function) {
            fnDown = true
            let start = DispatchWorkItem { [weak self] in self?.hotKeyStart() }
            pendingStart = start
            DispatchQueue.main.asyncAfter(deadline: .now() + fnHoldDelay, execute: start)
        } else if !down && fnDown {
            fnDown = false
            cancelPendingStart()
            session.endRecording()
        } else if fnDown && !alone {
            cancelPendingStart()
        }
    }

    private func hotKeyStart() {
        if AVCaptureDevice.authorizationStatus(for: .audio) == .denied {
            overlay.show("Microphone is off. Allow ClaudeDictate in Privacy & Security", color: .systemOrange,
                         pulse: false, hideAfter: 3.5)
            resultLine.title = "Last: microphone access is off"
            return
        }
        if session.state != .ready {
            overlay.show("Not ready: \(statusLine.title)", color: .systemOrange, pulse: false, hideAfter: 2.5)
        }
        session.beginRecording()
    }

    private func cancelPendingStart() {
        pendingStart?.cancel()
        pendingStart = nil
    }

    // MARK: Menu and status

    private func render(_ state: SessionState) {
        let symbol: String
        let text: String
        var needsSetup = false
        switch state {
        case .starting:
            sessionInput = AudioInputs.defaultID()
            (symbol, text) = ("hourglass", "Starting Claude Code…")
        case .ready:
            (symbol, text) = hotKeyRegistered
                ? ("mic", "Ready: hold \(hotKeyLabel) to dictate")
                : ("exclamationmark.triangle", "Allow ClaudeDictate under Accessibility to enable the \(hotKeyLabel) key")
        case .recording:
            (symbol, text) = ("mic.fill", "Recording… release \(hotKeyLabel) to stop")
        case .transcribing:
            (symbol, text) = ("ellipsis.circle", "Transcribing…")
        case .needsTrust:
            (symbol, text, needsSetup) = ("exclamationmark.triangle", "One-time setup needed", true)
        case .notInstalled:
            (symbol, text, needsSetup) = ("exclamationmark.triangle", "Claude Code is not installed", true)
        case .notSignedIn:
            (symbol, text, needsSetup) = ("exclamationmark.triangle", "Claude Code needs a subscription sign-in", true)
        case .stopped:
            (symbol, text) = ("mic.slash", "Claude session stopped")
        case .failed(let reason):
            (symbol, text) = ("exclamationmark.triangle", reason)
        }
        statusLine.title = text
        accessItem.isHidden = hotKeyRegistered
        if let button = statusItem.button {
            button.image = statusImage(symbol, recording: state == .recording, description: text)
            button.toolTip = "ClaudeDictate: \(text)"
        }
        switch state {
        case .recording:
            overlay.show("Recording… release \(hotKeyLabel) to stop", color: .systemRed, pulse: true)
        case .transcribing:
            overlay.show("Transcribing…", color: .systemYellow, pulse: true)
        case .ready:
            if restartWhenIdle {
                restartWhenIdle = false
                if AudioInputs.defaultID() != sessionInput {
                    log("microphone changed while busy; restarting Claude session")
                    DispatchQueue.main.async { self.session.start() }
                }
            }
            // After a dictation, deliver() already showed the result or hid the indicator.
            if !shownReadyHint {
                shownReadyHint = true
                if hotKeyRegistered {
                    overlay.show("ClaudeDictate is ready. Hold \(hotKeyLabel) to dictate", color: .systemGreen,
                                 pulse: false, hideAfter: 3)
                } else {
                    overlay.show("Almost ready: allow ClaudeDictate under Accessibility", color: .systemOrange,
                                 pulse: false, hideAfter: 6)
                }
            }
        default:
            overlay.hide()
        }
        setupItem.isHidden = !needsSetup
        // Explain a setup problem once, without waiting for the user to open the menu.
        if needsSetup && alertedFor != state {
            alertedFor = state
            DispatchQueue.main.async { self.showSetupHelp() }
        }
    }

    private func deliver(_ text: String?) {
        guard let text else {
            resultLine.title = "Last: no speech captured"
            overlay.show("No speech captured", color: .systemGray, pulse: false, hideAfter: 1.8)
            return
        }
        lastTranscript = text
        copyItem.isEnabled = true
        let pasteboard = NSPasteboard.general
        let saved = Self.snapshot(pasteboard)
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        pasteboard.setData(Data(), forType: NSPasteboard.PasteboardType("org.nspasteboard.TransientType"))
        guard AXIsProcessTrusted() else {
            resultLine.title = "Last: copied \(text.count) characters (press Command+V)"
            overlay.show("Copied. Press Command+V to paste", color: .systemGreen, pulse: false, hideAfter: 2.5)
            return
        }
        overlay.hide()
        let ours = pasteboard.changeCount
        let source = CGEventSource(stateID: .combinedSessionState)
        for keyDown in [true, false] {
            let event = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: keyDown)
            event?.flags = .maskCommand
            event?.post(tap: .cgAnnotatedSessionEventTap)
        }
        resultLine.title = "Last: pasted \(text.count) characters"
        // Put the previous clipboard back unless something else changed it meanwhile.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
            guard pasteboard.changeCount == ours else { return }
            pasteboard.clearContents()
            if !saved.isEmpty { pasteboard.writeObjects(saved) }
        }
    }

    private static func snapshot(_ pasteboard: NSPasteboard) -> [NSPasteboardItem] {
        (pasteboard.pasteboardItems ?? []).map { item in
            let copy = NSPasteboardItem()
            for type in item.types {
                if let data = item.data(forType: type) { copy.setData(data, forType: type) }
            }
            return copy
        }
    }

    // MARK: Microphone

    func menuNeedsUpdate(_ menu: NSMenu) {
        refreshMicrophones()
    }

    /// Lists the microphones each time the menu opens, so plugged-in devices show up.
    private func refreshMicrophones() {
        let devices = AudioInputs.all()
        let current = AudioInputs.defaultID()
        micMenu.removeAllItems()
        if devices.isEmpty {
            let none = NSMenuItem(title: "No microphones found", action: nil, keyEquivalent: "")
            none.isEnabled = false
            micMenu.addItem(none)
        }
        for device in devices {
            let item = NSMenuItem(title: device.name, action: #selector(chooseMicrophone(_:)), keyEquivalent: "")
            item.target = self
            item.tag = Int(device.id)
            item.state = device.id == current ? .on : .off
            micMenu.addItem(item)
        }
        micMenu.addItem(.separator())
        let note = NSMenuItem(title: "This also changes your Mac's sound input", action: nil, keyEquivalent: "")
        note.isEnabled = false
        micMenu.addItem(note)
        let name = devices.first { $0.id == current }?.name
        micItem.title = name.map { "Microphone: \($0)" } ?? "Microphone"
    }

    @objc private func chooseMicrophone(_ sender: NSMenuItem) {
        let id = AudioObjectID(sender.tag)
        guard id != AudioInputs.defaultID() else { return }
        if !AudioInputs.setDefault(id) {
            log("could not switch microphone")
            overlay.show("Could not switch to \(sender.title)", color: .systemOrange, pulse: false, hideAfter: 2.5)
        }
        // inputChanged() runs through the change listener and restarts the session.
    }

    /// Claude Code may keep using the microphone it started with, so the hidden
    /// session restarts on the new one. Changes often come in bursts, hence the delay.
    private func inputChanged() {
        refreshMicrophones()
        inputChangeWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.applyInputChange() }
        inputChangeWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: work)
    }

    private func applyInputChange() {
        guard AudioInputs.defaultID() != sessionInput else { return }
        switch session.state {
        case .ready, .failed:
            log("microphone changed; restarting Claude session")
            session.start()
        case .starting, .recording, .transcribing:
            restartWhenIdle = true
        default:
            break  // Setup is not finished; the next start uses the new microphone anyway.
        }
    }

    // MARK: Updates

    /// Runs at launch and once a day. A newer release is downloaded and checked
    /// in the background; the menu then offers "Restart to Update".
    private func quietUpdateCheck() {
        guard !checkingForUpdates else { return }
        Updates.fetchLatest { [weak self] result in
            guard let self, case .success(let release) = result else { return }
            self.noteRelease(release)
        }
    }

    private func noteRelease(_ release: Updates.Release) {
        guard Updates.isNewer(release.version, than: Updates.currentVersion) else {
            availableUpdate = nil
            showUpdateItem()
            return
        }
        availableUpdate = release
        log("update available: \(release.version)")
        if Updater.canInstall && release.dmg != nil {
            updater.prepare(release) { [weak self] problem in
                guard let self else { return }
                self.showUpdateItem()
                if problem == nil {
                    self.overlay.show("ClaudeDictate \(release.version) is ready: choose Restart to Update in the menu",
                                      color: .systemBlue, pulse: false, hideAfter: 5)
                }
            }
        }
        showUpdateItem()
    }

    private func showUpdateItem() {
        updateItem.isEnabled = !checkingForUpdates
        if checkingForUpdates {
            updateItem.title = "Checking for updates…"
        } else if let ready = updater.staged, availableUpdate?.version == ready.version {
            updateItem.title = "Restart to Update (v\(ready.version))"
        } else if updater.busy, let release = availableUpdate {
            updateItem.title = "Downloading v\(release.version)…"
            updateItem.isEnabled = false
        } else if let release = availableUpdate {
            updateItem.title = "Update available: v\(release.version)…"
        } else {
            updateItem.title = "Check for Updates…"
        }
    }

    @objc private func checkForUpdates() {
        if let ready = updater.staged, availableUpdate?.version == ready.version {
            restartToUpdate()
            return
        }
        guard !checkingForUpdates else { return }
        checkingForUpdates = true
        showUpdateItem()
        Updates.fetchLatest { [weak self] result in
            guard let self else { return }
            self.checkingForUpdates = false
            let alert = NSAlert()
            var page: URL?
            switch result {
            case .success(let release):
                self.noteRelease(release)
                if self.availableUpdate == nil {
                    alert.messageText = "ClaudeDictate is up to date"
                    alert.informativeText = "Version \(Updates.currentVersion) is the newest release."
                } else if Updater.canInstall && release.dmg != nil {
                    alert.messageText = "ClaudeDictate \(release.version) is downloading"
                    alert.informativeText = "When it is ready, the menu shows \"Restart to Update\"."
                } else {
                    alert.messageText = "ClaudeDictate \(release.version) is available"
                    alert.informativeText = "You have version \(Updates.currentVersion). This copy cannot update "
                        + "itself here, so open the release page, download ClaudeDictate.dmg and follow its "
                        + "install steps."
                    alert.addButton(withTitle: "Open Release Page")
                    alert.addButton(withTitle: "Later")
                    page = release.page
                }
            case .failure(let error):
                self.showUpdateItem()
                log("update check failed: \(error.localizedDescription)")
                alert.messageText = "Could not check for updates"
                alert.informativeText = error.localizedDescription
            }
            NSApp.activate(ignoringOtherApps: true)
            if alert.runModal() == .alertFirstButtonReturn, let page {
                NSWorkspace.shared.open(page)
            }
        }
    }

    /// Quits this copy; a small script swaps in the new app and opens it.
    private func restartToUpdate() {
        guard updater.install() else {
            overlay.show("Could not start the update", color: .systemOrange, pulse: false, hideAfter: 3)
            return
        }
        NSApp.terminate(nil)
    }

    @objc private func openAccessibility() {
        let pane = "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
        if let url = URL(string: pane) { NSWorkspace.shared.open(url) }
    }
    @objc private func openKeyboardSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.Keyboard-Settings.extension") {
            NSWorkspace.shared.open(url)
        }
    }

    /// Explains what is missing and offers the one action that fixes it.
    @objc private func showSetupHelp() {
        let alert = NSAlert()
        var actions: [() -> Void] = []
        func add(_ title: String, _ action: @escaping () -> Void) {
            alert.addButton(withTitle: title)
            actions.append(action)
        }
        switch session.state {
        case .notInstalled:
            alert.messageText = "Claude Code is not installed"
            alert.informativeText = "ClaudeDictate uses the voice dictation built into Claude Code. "
                + "Install Claude Code, sign in with your Claude subscription, then choose Try Again."
            add("Try Again") { self.session.start() }
            add("Open Install Page") { NSWorkspace.shared.open(URL(string: "https://claude.com/claude-code")!) }
        case .notSignedIn(let reason):
            alert.messageText = "Sign in to Claude Code"
            alert.informativeText = "\(reason)\n\nOpen Terminal, run this command, sign in with your Claude "
                + "subscription account, then choose Try Again:\n\nclaude auth login"
            add("Try Again") { self.session.start() }
            add("Copy Command") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString("claude auth login", forType: .string)
            }
        case .needsTrust:
            alert.messageText = "One-time setup"
            alert.informativeText = "Claude Code asks whether it may work in the folder it is started in. "
                + "ClaudeDictate starts it in its own empty folder:\n\n\(sessionDir.path)\n\n"
                + "Choose Approve to answer \"Yes, I trust this folder\" for that folder."
            add("Approve") { self.session.approveTrust() }
        default:
            return
        }
        add("Later") {}
        NSApp.activate(ignoringOtherApps: true)
        let index = alert.runModal().rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue
        if actions.indices.contains(index) { actions[index]() }
    }

    // MARK: Start at login

    /// Turns "Start at login" on the first time the app runs from an Applications folder.
    private func setUpLoginItem() {
        let installed = Bundle.main.bundlePath.contains("/Applications/")
        if installed && !UserDefaults.standard.bool(forKey: "loginItemConfigured") {
            UserDefaults.standard.set(true, forKey: "loginItemConfigured")
            setLoginItem(enabled: true)
        }
        loginItem.state = SMAppService.mainApp.status == .enabled ? .on : .off
        log("start at login enabled: \(SMAppService.mainApp.status == .enabled)")
    }

    private func setLoginItem(enabled: Bool) {
        do {
            if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            log("start at login could not be changed: \(error.localizedDescription)")
        }
    }

    @objc private func toggleLoginItem() {
        setLoginItem(enabled: SMAppService.mainApp.status != .enabled)
        loginItem.state = SMAppService.mainApp.status == .enabled ? .on : .off
    }
    @objc private func restartSession() { session.start() }
    @objc private func quit() { NSApp.terminate(nil) }
    @objc private func copyLast() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(lastTranscript, forType: .string)
    }
}

// MARK: - Entry point

try? fm.createDirectory(at: dataDir, withIntermediateDirectories: true)
if CommandLine.arguments.contains("--selftest") {
    runSelfTest(approveTrust: CommandLine.arguments.contains("--approve-trust"))
}
if let flag = CommandLine.arguments.firstIndex(of: "--render-check"), CommandLine.arguments.count > flag + 1 {
    renderCheck(into: CommandLine.arguments[flag + 1])
}
let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
