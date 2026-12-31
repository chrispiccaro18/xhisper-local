import AppKit
import FluidAudio
import XhisperCore

// Xhisper --transcribe FILE prints what a dictation of the file would insert,
// without the app: to test the model and the settings
let arguments = CommandLine.arguments
if arguments.count == 3, arguments[1] == "--transcribe" {
    Task {
        do {
            let samples = try AudioConverter().resampleAudioFile(URL(fileURLWithPath: arguments[2]))
            let config = Config.load()
            let transcriber = Transcriber(multilingual: config.isMultilingual)
            try await transcriber.warmUp()
            Cleanup(config)?.preload()
            let start = Date()
            let dictation = try await dictatedText(samples, transcriber: transcriber, config: config)
            print(dictation?.text ?? "(no speech detected)")
            let timing = String(
                format: "%.1fs of audio in %.3fs\n", Double(samples.count) / Recorder.sampleRate,
                Date().timeIntervalSince(start))
            FileHandle.standardError.write(Data(timing.utf8))
            exit(0)
        } catch {
            FileHandle.standardError.write(Data("\(error)\n".utf8))
            exit(1)
        }
    }
    dispatchMain()
}

// Xhisper --auto-stop FILE prints when a tapped recording of the file would
// stop by itself
if arguments.count == 3, arguments[1] == "--auto-stop" {
    Task {
        do {
            let samples = try AudioConverter().resampleAudioFile(URL(fileURLWithPath: arguments[2]))
            let config = Config.load()
            let transcriber = Transcriber(multilingual: config.isMultilingual)
            var watcher = SilenceWatcher(transcriber: transcriber, limit: config.autoStopSeconds)
            switch await watcher.hasExpired(samples) {
            case true?: print(String(format: "stops at %.0fs", Double(watcher.position) / Recorder.sampleRate))
            case false?: print("doesn't stop")
            case nil: print("speech detection unavailable")
            }
            exit(0)
        } catch {
            FileHandle.standardError.write(Data("\(error)\n".utf8))
            exit(1)
        }
    }
    dispatchMain()
}

// Xhisper --preview FILE prints what the live preview would show while the
// file was being recorded
if arguments.count == 3, arguments[1] == "--preview" {
    Task {
        do {
            let samples = try AudioConverter().resampleAudioFile(URL(fileURLWithPath: arguments[2]))
            let config = Config.load()
            let transcriber = Transcriber(multilingual: config.isMultilingual)
            try await transcriber.warmUp()
            var preview = LivePreview(transcriber: transcriber, config: config)
            for total in stride(from: 11_200, through: samples.count, by: 11_200) {  // 0.7s
                let start = Date()
                let text = await preview.update(Array(samples[..<total].suffix(LivePreview.window)), total: total)
                print(String(format: "%5.1fs %.3fs ", Double(total) / Recorder.sampleRate, Date().timeIntervalSince(start))
                    + (text ?? "-"))
            }
            exit(0)
        } catch {
            FileHandle.standardError.write(Data("\(error)\n".utf8))
            exit(1)
        }
    }
    dispatchMain()
}

MainActor.assumeIsolated {
    let delegate = App()
    NSApplication.shared.delegate = delegate
    NSApplication.shared.setActivationPolicy(.accessory)
    withExtendedLifetime(delegate) { NSApplication.shared.run() }
}
