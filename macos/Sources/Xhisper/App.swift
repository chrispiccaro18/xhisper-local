import AVFoundation
import AppKit
import XhisperCore

@MainActor
final class App: NSObject, NSApplicationDelegate, NSMenuDelegate {
    /// Audio kept after the shortcut is released, so the last word isn't cut
    private static let tail: Duration = .milliseconds(200)
    private static let maxRecording: TimeInterval = 30 * 60

    private var config = Config.load()
    private var transcriber: Transcriber!
    private var monitor: ShortcutMonitor!
    private let paster = Paster()
    private let status = StatusWindow()
    private let muter = OutputMuter()
    private lazy var sounds = Sounds(config.sounds)
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)

    private var recorder: Recorder?
    private var isHold = false
    private var pipeline: Task<Void, Never>?
    private var transcribing = 0
    private var loadProgress: Double?
    private var lastDictation: Dictation?
    /// The last text inserted, where, and the input count then
    private var lastInsertion: (text: String, app: pid_t, inputs: Int)?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu
        status.atTop = config.statusAtTop
        updateIcon()
        monitor = ShortcutMonitor(key: shortcutKey(), holdToTalk: config.holdToTalk) { [weak self] in
            self?.perform($0)
        }
        loadTranscriber()
        AVCaptureDevice.requestAccess(for: .audio) { granted in
            Log.write("microphone permission: \(granted ? "granted" : "denied")")
        }
        let prompt = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        _ = AXIsProcessTrustedWithOptions([prompt: true] as CFDictionary)
        checkAccessibility()
        // The permission can be granted or revoked at any time, without notice
        Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.checkAccessibility() }
        }
    }

    /// `xhisper://start`, for scripts. `monitor` is still nil if the URL
    /// launched the app; that only launches it.
    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls {
            guard url.scheme?.lowercased() == "xhisper", url.host() == "start" else {
                Log.write("ignored an unknown URL")
                continue
            }
            Log.write("start requested by URL")
            monitor?.startDictation()
        }
    }

    private func checkAccessibility() {
        let trusted = AXIsProcessTrusted()
        if trusted, !monitor.isRunning {
            if monitor.start() { Log.write("listening for \(config.macShortcut)") }
        } else if !trusted, monitor.isRunning {
            monitor.stop()
            Log.write("accessibility permission revoked")
            cancelRecording()
        } else {
            return
        }
        updateIcon()
    }

    private func shortcutKey() -> ShortcutMonitor.Key {
        if let key = ShortcutMonitor.Key.all[config.macShortcut] { return key }
        Log.write("unknown mac-shortcut \"\(config.macShortcut)\": using right-option")
        config.macShortcut = "right-option"
        return .fallback
    }

    private func loadTranscriber() {
        let transcriber = Transcriber(multilingual: config.isMultilingual) { [weak self] progress in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.loadProgress = progress } }
        }
        self.transcriber = transcriber
        Task {
            do {
                try await transcriber.warmUp()
            } catch {
                Log.write("loading the model failed: \(error)")
                status.show("Couldn't load the speech model (see log)", for: 4)
            }
        }
    }

    func applicationWillTerminate(_ notification: Notification) { muter.restore() }

    // MARK: - Dictation

    private func perform(_ action: ShortcutMachine.Action) {
        switch action {
        case .start:
            startRecording()
        case .held:
            isHold = true
        case .stop:
            finishRecording()
        case .cancel(let silent):
            cancelRecording(silent: silent)
            if !silent { status.show("Cancelled", for: 0.8) }
        }
    }

    private func startRecording() {
        let pressed = ProcessInfo.processInfo.systemUptime
        guard AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else {
            monitor.reset()
            status.show("Allow the microphone in System Settings › Privacy & Security", for: 4)
            return
        }
        let app = NSWorkspace.shared.frontmostApplication
        if config.smartInsert, let app { CursorContext.prepare(app) }
        Cleanup(config)?.preload()
        if let app, let email = EmailFormat(config), email.applies(to: app) { email.preload() }
        let recorder = Recorder()
        self.recorder = recorder
        isHold = false
        recorder.start { [weak self] error in
            Log.write("recording failed: \(error)")
            guard let self, self.recorder === recorder else { return }
            monitor.reset()
            cancelRecording()
            status.show("Recording failed: \(error.localizedDescription)", for: 4)
        }
        // Muted from the start, or what's playing would be recorded; only the
        // start sound goes first, while the microphone starts up
        let playing = config.muteWhileDictating && OutputMuter.outputIsRunning
        if let sounds {
            sounds.playStart { [weak self] in
                if !playing { self?.mute(for: recorder, pressedAt: pressed, leaked: false) }
            }
            // The end of the sound is reported ~0.1s late
            if playing {
                DispatchQueue.main.asyncAfter(deadline: .now() + Sounds.duration + 0.02) { [weak self] in
                    self?.mute(for: recorder, pressedAt: pressed, leaked: true)
                }
            }
        } else {
            mute(for: recorder, pressedAt: pressed, leaked: playing)
        }
        if config.livePreview { showPreview(of: recorder) }
        stopWhenSilent(recorder, startedIn: app?.processIdentifier)
        // Not at once: the press may be the start of a key combination
        status.show("Recording", recording: true, after: 0.25)
        updateIcon()
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.maxRecording) { [weak self, weak recorder] in
            guard let self, let recorder, self.recorder === recorder else { return }
            monitor.reset()
            finishRecording()
        }
    }

    /// `leaked`: something was playing until now, so what's recorded so far is
    /// left out
    private func mute(for recorder: Recorder, pressedAt pressed: TimeInterval, leaked: Bool) {
        guard config.muteWhileDictating, self.recorder === recorder else { return }
        muter.mute(for: recorder)
        let muted = ProcessInfo.processInfo.systemUptime
        // The output takes a moment to go quiet
        if leaked { recorder.discardAudio(before: muted + 0.04) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
            guard let audio = recorder.audioStart else { return }
            Log.write(String(format: "after the press: muted at %.0fms, microphone started at %.0fms" + (leaked ? ", audio before the mute left out" : ""),
                (muted - pressed) * 1000, (audio - pressed) * 1000))
        }
    }

    private func showPreview(of recorder: Recorder) {
        var preview = LivePreview(transcriber: transcriber, config: config)
        Task { [weak self] in
            while true {
                try? await Task.sleep(for: LivePreview.interval)
                guard let self, self.recorder === recorder else { return }
                let latest = recorder.latest(LivePreview.window)
                let text = await preview.update(latest.samples, total: latest.total)
                if let text, self.recorder === recorder { status.showPreview(text) }
            }
        }
    }

    /// Ends a tapped recording that was probably left on by accident. A hold
    /// can't be: it ends at the release.
    private func stopWhenSilent(_ recorder: Recorder, startedIn app: pid_t?) {
        guard config.autoStopSeconds > 0 else { return }
        var watcher = SilenceWatcher(transcriber: transcriber, limit: config.autoStopSeconds)
        Task { [weak self] in
            while true {
                try? await Task.sleep(for: .seconds(2))
                guard let self, self.recorder === recorder, !isHold else { return }
                guard let expired = await watcher.hasExpired(recorder.samples(from: watcher.position)) else {
                    return Log.write("auto-stop unavailable: no speech detection")
                }
                guard expired else { continue }
                guard self.recorder === recorder else { return }
                Log.write("stopped after \(Int(config.autoStopSeconds))s without speech")
                monitor.reset()
                finishRecording(startedIn: app)
                return
            }
        }
    }

    private func cancelRecording(silent: Bool = false) {
        guard let recorder else { return }
        self.recorder = nil
        Task {
            _ = await recorder.stop()
            muter.unmute(for: recorder)
            if !silent { sounds?.playStop() }
        }
        status.hide()
        updateIcon()
    }

    /// `startedIn`: insert the text only if that app is still in front. For a
    /// recording that stopped by itself, when the user may be elsewhere.
    private func finishRecording(startedIn app: pid_t? = nil) {
        guard let recorder else { return }
        self.recorder = nil
        transcribing += 1
        updateIcon()
        status.show(loadProgress == nil ? "Transcribing…" : "Loading the speech model…", after: 0.3)
        let (config, transcriber, previous) = (config, transcriber!, pipeline)
        // Starts now so the tail is measured from the release, even while an
        // earlier dictation is being transcribed
        let recording = Task {
            try? await Task.sleep(for: Self.tail)
            let samples = await recorder.stop()
            muter.unmute(for: recorder)
            sounds?.playStop()
            return samples
        }
        pipeline = Task {
            await previous?.value
            let samples = await recording.value
            let start = Date()
            let result: Result<Dictation?, Error>
            do {
                result = .success(try await dictatedText(samples, transcriber: transcriber, config: config))
            } catch {
                result = .failure(error)
            }
            transcribing -= 1
            updateIcon()
            await finish(result, startedIn: app, seconds: Double(samples.count) / Recorder.sampleRate, took: Date().timeIntervalSince(start))
        }
    }

    private func finish(_ result: Result<Dictation?, Error>, startedIn app: pid_t?, seconds: Double, took: TimeInterval)
        async
    {
        let timing = String(format: "%.1fs of audio in %.2fs", seconds, took)
        // A new recording may be showing its status
        let canShow = recorder == nil
        switch result {
        case .success(let dictation?):
            Log.write("transcribed \(timing), \(dictation.text.count) characters")
            lastDictation = dictation
            if let app, NSWorkspace.shared.frontmostApplication?.processIdentifier != app {
                Log.write("not inserted: another app is in front")
                if canShow { status.show("Recording stopped. Use Copy Last Dictation in the menu", for: 5) }
                return
            }
            let text = await emailFormatted(dictation.text)
            if text != dictation.text { lastDictation = Dictation(text: text, original: dictation.original) }
            if recorder == nil { status.hide() }
            await insert(text)
        case .success(nil):
            Log.write("no speech: \(timing)")
            if canShow { status.show("No speech detected", for: 1) }
        case .failure(let error):
            Log.write("transcription failed: \(error)")
            if canShow { status.show("Transcription failed (see log)", for: 3) }
        }
    }

    /// Formatted if it goes into the body of an email
    private func emailFormatted(_ text: String) async -> String {
        guard let email = EmailFormat(config), let app = NSWorkspace.shared.frontmostApplication,
            email.applies(to: app), await !CursorContext.isSingleLine(in: app.processIdentifier)
        else { return text }
        if recorder == nil { status.show("Formatting…", after: 0.3) }
        return await email.run(text)
    }

    private func insert(_ text: String) async {
        let app = NSWorkspace.shared.frontmostApplication
        var fitted = text
        if config.smartInsert, let app, let context = await context(in: app) {
            fitted = fitToContext(text, before: context.before, after: context.after)
        }
        paster.paste(fitted)
        lastInsertion = app.map { (fitted, $0.processIdentifier, monitor.inputCount) }
    }

    /// What's around the cursor. Where the field doesn't tell, it is still
    /// known right after a dictation: that dictation.
    private func context(in app: NSRunningApplication) async -> CursorContext? {
        let pid = app.processIdentifier
        var (context, note): (CursorContext?, String) = (nil, "terminal")
        if !CursorContext.isTerminal(app) { (context, note) = await CursorContext.read(from: pid) }
        if context == nil, let last = lastInsertion, last.app == pid, last.inputs == monitor.inputCount {
            context = CursorContext(before: last.text, after: "")
            note += ", after the last dictation"
        }
        Log.write("context in \(app.bundleIdentifier ?? "?"): \(note)")
        return context
    }

    private func updateIcon() {
        let name = !monitorIsRunning ? "mic.slash" : recorder != nil ? "mic.fill" : transcribing > 0 ? "waveform" : "mic"
        let image = NSImage(systemSymbolName: name, accessibilityDescription: "xhisper")
        image?.isTemplate = true
        statusItem.button?.image = image
    }

    private var monitorIsRunning: Bool { monitor?.isRunning ?? false }

    // MARK: - Menu

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        func add(_ title: String, _ action: Selector? = nil) {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
            item.target = self
            menu.addItem(item)
        }
        if let loadProgress {
            add("Loading the speech model… \(Int(loadProgress * 100))%")
        } else if monitorIsRunning {
            let key = config.macShortcut.replacingOccurrences(of: "-", with: " ").capitalized
            add(config.holdToTalk ? "Hold \(key) to talk, or tap it to start and stop" : "Tap \(key) to start and stop")
        }
        if !monitorIsRunning { add("Allow Accessibility…", #selector(openAccessibility)) }
        if AVCaptureDevice.authorizationStatus(for: .audio) == .denied {
            add("Allow Microphone…", #selector(openMicrophone))
        }
        menu.addItem(.separator())
        add("Copy Last Dictation", lastDictation == nil ? nil : #selector(copyLast))
        if let lastDictation, lastDictation.original != lastDictation.text {
            add("Copy It as Dictated", #selector(copyOriginal))
        }
        menu.addItem(.separator())
        let soundsItem = NSMenuItem(title: "Sounds", action: nil, keyEquivalent: "")
        let submenu = NSMenu()
        for name in Sounds.options.map(\.name) + ["off"] {
            let item = NSMenuItem(title: name.capitalized, action: #selector(chooseSounds), keyEquivalent: "")
            item.target = self
            item.representedObject = name
            item.state = name == config.sounds ? .on : .off
            submenu.addItem(item)
        }
        soundsItem.submenu = submenu
        menu.addItem(soundsItem)
        add("Edit Settings…", #selector(editSettings))
        add("Reload Settings", #selector(reloadSettings))
        add("Show Log", #selector(showLog))
        menu.addItem(.separator())
        add("Quit xhisper", #selector(quit))
    }

    @objc private func copyLast() {
        if let lastDictation { paster.copy(lastDictation.text) }
    }

    @objc private func copyOriginal() {
        if let lastDictation { paster.copy(lastDictation.original) }
    }

    /// Saves the choice and plays it
    @objc private func chooseSounds(_ item: NSMenuItem) {
        guard let name = item.representedObject as? String else { return }
        createSettings()
        do {
            let text = try String(contentsOf: Config.fileURL, encoding: .utf8)
            // Not atomically: that would replace a symlink to the file
            try Config.setting("start-stop-sounds", to: name, in: text)
                .write(to: Config.fileURL, atomically: false, encoding: .utf8)
        } catch {
            Log.write("saving the settings failed: \(error)")
            status.show("Couldn't save the settings (see log)", for: 3)
        }
        config.sounds = name
        sounds = Sounds(name)
        guard let sounds, recorder == nil else { return }
        sounds.playStart {}
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { sounds.playStop() }
    }

    @objc private func editSettings() {
        createSettings()
        openAsText(Config.fileURL)
    }

    private func createSettings() {
        let url = Config.fileURL
        if !FileManager.default.fileExists(atPath: url.path), let sample = Bundle.main.url(
            forResource: "default_xhisperrc", withExtension: nil) {
            try? FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? FileManager.default.copyItem(at: sample, to: url)
        }
    }

    @objc private func reloadSettings() {
        let old = config
        config = Config.load()
        status.atTop = config.statusAtTop
        sounds = Sounds(config.sounds)
        monitor.configure(key: shortcutKey(), holdToTalk: config.holdToTalk)
        if config.isMultilingual != old.isMultilingual { loadTranscriber() }
        status.show("Settings reloaded", for: 1)
    }

    @objc private func showLog() { openAsText(Log.url) }
    @objc private func openAccessibility() { openPrivacy("Privacy_Accessibility") }
    @objc private func openMicrophone() { openPrivacy("Privacy_Microphone") }
    @objc private func quit() { NSApp.terminate(nil) }

    private func openAsText(_ url: URL) {
        NSWorkspace.shared.open(
            [url], withApplicationAt: URL(fileURLWithPath: "/System/Applications/TextEdit.app"),
            configuration: NSWorkspace.OpenConfiguration())
    }

    private func openPrivacy(_ pane: String) {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)")!)
    }
}
