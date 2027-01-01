import Testing

@testable import XhisperCore

@Suite struct ConfigTests {
    @Test func parsesLikeTheShellVersion() {
        let config = Config(parsing: """
            # comment : ignored
            parakeet-model : nemo-parakeet-tdt-0.6b-v3   # multilingual
            transcription-corrections : "see sharp=C#,a=b # c" # note
            silence-threshold  : -42
            hold-to-talk : off
            mac-shortcut : Right-Command
            insert-method : ibus
            """)
        #expect(config.isMultilingual)
        #expect(config.corrections == "see sharp=C#,a=b # c")
        #expect(config.silenceThreshold == -42)
        #expect(!config.holdToTalk)
        #expect(config.removeFillers)
        #expect(config.macShortcut == "right-command")
    }

    @Test func changesOneSetting() {
        let text = "# start-stop-sounds : x\nstart-stop-sounds : on # note\nhold-to-talk : on\n"
        #expect(Config.setting("start-stop-sounds", to: "low", in: text)
            == "# start-stop-sounds : x\nstart-stop-sounds : low\nhold-to-talk : on\n")
        #expect(Config.setting("a", to: "b", in: "c : d") == "c : d\na : b\n")
    }

    @Test func keepsHashInsideWord() {
        #expect(Config(parsing: "transcription-corrections : see sharp=C#").corrections == "see sharp=C#")
        #expect(Config(parsing: "transcription-corrections : \"\"").corrections == "")
    }
}

@Suite struct CorrectionTests {
    @Test func longestFirstWholePhrases() {
        let rules = "clawed=Claude,clawed code=Claude Code, bad pair"
        #expect(applyCorrections("Clawed code and clawed, not declawed.", rules: rules)
            == "Claude Code and Claude, not declawed.")
    }

    @Test func literalText() {
        #expect(applyCorrections("I like c++ and a.b", rules: "c++=C++,a.b=$1") == "I like C++ and $1")
        #expect(applyCorrections("axb", rules: "a.b=no") == "axb")
    }
}

@Suite struct FillerTests {
    // Expected values are the output of drop_fillers in xhisper_transcribe.py
    @Test(arguments: [
        ("Um, I think so.", "I think so."),
        ("I, uh, think so.", "I, think so."),
        ("Well um.", "Well."),
        ("The umbrella, error and ER.", "The umbrella, error and ER."),
        ("uh-huh", "uh-huh"),
        ("Uh mm mm mm.", ""),
        ("Mm-mm-mm.", ""),
        ("Hmm, maybe", "Hmm, maybe"),
        ("Yes. Uh, then go", "Yes. Then go"),
        ("", ""),
        ("He said \"um, hello\" and (uh) left", "He said \"hello\" and () left"),
        ("Um... so\nuh, next line, um", "So\nnext line"),
        ("I uh… er, went. Ah! Yes, um?", "I went. Yes?"),
    ])
    func dropsFillers(input: String, expected: String) {
        #expect(dropFillers(input) == expected)
    }
}

@Suite struct SmartInsertTests {
    // Text, before, after, and the output of fit_to_context in xhisper_ime.py
    @Test(arguments: [
        ["And then we left.", "Hello", "", " and then we left."],
        ["And then we left.", "Done.", "", " And then we left."],
        ["I think so.", "Hello ", "", "I think so."],
        ["The store.", "", "", "The store."],
        ["The store.", "comma, ", " word", "the store"],
        ["Alice went home.", "comma, ", "", "Alice went home."],
        ["NASA launched it!", "Hello", ".", " NASA launched it"],
        ["wait...", "Done.", " word", " Wait..."],
        ["Okay", "He said \"", "word", "okay "],
        ["a", "Line\n", "", "A"],
        [".", "Hello", "", "."],
    ])
    func fits(c: [String]) {
        #expect(fitToContext(c[0], before: c[1], after: c[2]) == c[3])
    }
}

@Suite struct PreviewTests {
    @Test func showsTheEndFromAWordStart() {
        #expect(previewText("one two three") == "one two three")
        #expect(previewText("one two three", limit: 9) == "…two three")
        #expect(previewText("ne two three", cut: true) == "…two three")
        #expect(previewText("extraordinary", limit: 5) == "extraordinary")
        #expect(previewText(" ") == "")
    }

    @Test func settings() {
        #expect(Config().livePreview && !Config().muteWhileDictating)
        #expect(Config(parsing: "media-while-dictating : mute").muteWhileDictating)
        #expect(!Config(parsing: "streaming-preedit : off").livePreview)
        #expect(Config().statusAtTop && !Config(parsing: "status-position : bottom").statusAtTop)
    }
}

@Suite struct EmailTests {
    static let dictated = "Hi Jordan, thanks for the draft. I think we we should cut the part about pricing, and "
        + "the camera is been fixed. Thanks, Chris."

    @Test func acceptsFormatting() {
        #expect(isFaithfulEmail(
            "Hi Jordan,\n\nThanks for the draft. I think we should cut the part about pricing, and the camera has been "
                + "fixed.\n\nThanks,\nChris", to: Self.dictated))
    }

    @Test func rejectsAdditionsAndLosses() {
        #expect(!isFaithfulEmail(Self.dictated + "\n\nBest regards,\nApple Inc.", to: Self.dictated))
        #expect(!isFaithfulEmail("Subject: Draft\n\n" + Self.dictated, to: Self.dictated))
        #expect(!isFaithfulEmail("Hi Jordan,\n\nThanks for the draft.", to: Self.dictated))
        #expect(!isFaithfulEmail("", to: Self.dictated))
    }

    @Test func tidiesParagraphs() {
        #expect(tidyParagraphs("\nHi,  \n\n\n\nThere\nYou \n") == "Hi,\n\nThere\nYou")
    }
}

@Suite struct CleanupTests {
    @Test func acceptsOnlyPlausibleResults() {
        #expect(isPlausibleCleanup("Send it to Alice.", of: "Send it to Bob, wait, no, Alice."))
        #expect(isPlausibleCleanup("Yes.", of: "No, wait, yes."))
        #expect(!isPlausibleCleanup("", of: "Hello."))
        let long = "Write an email to Jordan about the delayed shipment and ask for a new date."
        #expect(!isPlausibleCleanup("Subject: Delay. Hi Jordan, " + long + " Best regards, me", of: long))
        #expect(!isPlausibleCleanup("Write an email.", of: long))
    }
}

@Suite struct SilenceTimerTests {
    @Test func countsFromTheLastSpeech() {
        var timer = SilenceTimer(limit: 3)
        timer.add([false, false, true, false, false], seconds: 1)
        #expect(!timer.expired)
        timer.add([false], seconds: 1)
        #expect(timer.expired)
    }

    @Test func zeroNeverExpires() {
        var timer = SilenceTimer(limit: 0)
        timer.add([false, false], seconds: 1000)
        #expect(!timer.expired)
        #expect(Config().autoStopSeconds == 60)
        #expect(Config(parsing: "auto-stop-seconds : 0").autoStopSeconds == 0)
    }
}

@Suite struct ShortcutTests {
    @Test func tapToggles() {
        var m = ShortcutMachine()
        #expect(m.shortcutDown(at: 0) == .start)
        #expect(m.shortcutUp(at: 0.1) == nil)
        #expect(m.thresholdPassed(at: 0.5) == nil)
        #expect(m.shortcutDown(at: 3) == nil)
        #expect(m.shortcutUp(at: 3.1) == .stop)
        #expect(!m.isActive)
    }

    @Test func holdStopsAtRelease() {
        var m = ShortcutMachine()
        #expect(m.shortcutDown(at: 0) == .start)
        #expect(m.thresholdPassed(at: 0.5) == .held)
        #expect(m.otherInput() == nil)
        #expect(m.shortcutUp(at: 4) == .stop)
    }

    @Test func staleThresholdTimerIsIgnored() {
        var m = ShortcutMachine()
        _ = m.shortcutDown(at: 0)
        _ = m.otherInput()
        #expect(m.shortcutUp(at: 0.2) == nil)
        #expect(m.shortcutDown(at: 0.3) == .start)
        #expect(m.thresholdPassed(at: 0.5) == nil)
        #expect(m.thresholdPassed(at: 0.8) == .held)
    }

    @Test func chordsNeitherStartNorStop() {
        var m = ShortcutMachine()
        #expect(m.shortcutDown(at: 0) == .start)
        #expect(m.otherInput() == .cancel(silent: true))
        #expect(m.shortcutUp(at: 0.2) == nil)

        _ = m.shortcutDown(at: 1)
        _ = m.shortcutUp(at: 1.1)
        #expect(m.otherInput() == nil)  // typing during a toggled dictation
        _ = m.shortcutDown(at: 2)
        #expect(m.otherInput() == nil)
        #expect(m.shortcutUp(at: 2.1) == nil)
        #expect(m.isActive)
    }

    @Test func escapeCancels() {
        var m = ShortcutMachine()
        #expect(m.escape() == nil)
        _ = m.shortcutDown(at: 0)
        _ = m.thresholdPassed(at: 0.5)
        #expect(m.escape() == .cancel(silent: false))
        #expect(m.shortcutUp(at: 1) == nil)
    }

    @Test func startedByScriptStopsAtTap() {
        var m = ShortcutMachine()
        #expect(m.startToggled() == .start)
        #expect(m.startToggled() == nil)
        #expect(m.thresholdPassed(at: 5) == nil)
        #expect(m.shortcutDown(at: 6) == nil)
        #expect(m.startToggled() == nil)
        #expect(m.shortcutUp(at: 6.1) == .stop)
        #expect(!m.isActive)
    }

    @Test func holdToTalkOff() {
        var m = ShortcutMachine(holdToTalk: false)
        #expect(m.shortcutDown(at: 0) == .start)
        #expect(m.thresholdPassed(at: 0.5) == nil)
        #expect(m.shortcutUp(at: 2) == nil)
        #expect(m.isActive)
    }
}
