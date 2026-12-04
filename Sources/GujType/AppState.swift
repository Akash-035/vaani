import AppKit
import AVFoundation
import ApplicationServices
import Combine

enum OutputMode: String, CaseIterable, Identifiable {
    case gujarati = "Gujarati"
    case gujlish = "Gujlish"
    case hindi = "Hindi (देवनागरी)"
    case hinglish = "Hinglish (Roman)"
    case english = "English fallback"
    var id: String { rawValue }
}

enum TranscriptionProvider: String, CaseIterable, Identifiable {
    case local = "Local on this Mac"
    case beta = "Vaani Cloud (beta)"
    var id: String { rawValue }
}

enum PermissionState {
    case unknown, granted, denied
}

struct DictationRecord: Identifiable, Codable, Hashable {
    let id: UUID
    let text: String
    let mode: String
    let provider: String
    let date: Date
    let duration: TimeInterval

    var wordCount: Int { text.split(whereSeparator: { $0.isWhitespace }).count }
}

@MainActor
final class AppState: ObservableObject {
    @Published var microphonePermission: PermissionState = .unknown
    @Published var accessibilityPermission: PermissionState = .unknown
    @Published var isRecording = false
    @Published var microphoneID = UserDefaults.standard.string(forKey: "microphoneID") ?? "" {
        didSet { UserDefaults.standard.set(microphoneID, forKey: "microphoneID") }
    }
    @Published private(set) var microphones: [MicrophoneInput] = []
    @Published private(set) var microphoneLevel = 0.0
    @Published private(set) var microphoneName = "System default"
    @Published private(set) var isTestingMicrophone = false
    @Published private(set) var microphoneTestResult = "Test the selected microphone before dictating."
    private var microphoneTestTask: Task<Void, Never>?
    @Published var outputMode: OutputMode {
        didSet { UserDefaults.standard.set(outputMode.rawValue, forKey: "outputMode") }
    }
    @Published var transcriptionProvider: TranscriptionProvider {
        didSet { UserDefaults.standard.set(transcriptionProvider.rawValue, forKey: "transcriptionProvider") }
    }
    @Published private(set) var shortcut: Hotkey
    @Published private(set) var isCapturingShortcut = false
    @Published private(set) var shortcutMessage: String?
    @Published var status = "Ready"
    @Published var lastTranscript = ""
    @Published var lastOutput = ""
    private let betaAPIEndpoint = "https://srv2236406.hstgr.cloud"
    @Published private(set) var cloudUsername: String
    @Published private(set) var cloudUsage: VaaniBetaTranscriber.Usage?
    @Published private(set) var betaSessionExpiresAt: Date?
    @Published var useLivePreview: Bool {
        didSet { UserDefaults.standard.set(useLivePreview, forKey: "useLivePreview") }
    }
    @Published var typeWhileSpeaking: Bool {
        didSet { UserDefaults.standard.set(typeWhileSpeaking, forKey: "typeWhileSpeaking") }
    }
    @Published var liveTranscript = ""
    @Published var isProcessing = false
    @Published private(set) var dictationError: String?
    private var dictationSessionID = UUID()
    @Published private(set) var personalDictionary: [String] {
        didSet { UserDefaults.standard.set(personalDictionary, forKey: "personalDictionary") }
    }
    @Published private(set) var history: [DictationRecord] {
        didSet { saveHistory() }
    }

    let recorder = AudioRecorder()
    let whisperTranscriber: any LocalTranscribing = WhisperTranscriber()
    let gujaratiTranscriber: any LocalTranscribing = GujaratiIndicTranscriber()
    let inserter = FocusedTextInserter()
    private var hotkeyMonitor: HotkeyMonitor?
    private var shortcutCapture: Any?
    private var recordingStartedAt: Date?
    private var recordingOutputMode: OutputMode?
    private var liveStreamer: LiveSarvamStreaming?
    private var livePresentation = LiveTranscriptPresentation()
    private var liveUpdateTask: Task<Void, Never>?
    private var liveComposition: LiveTextComposition?
    private var liveFallbackTarget: LiveInsertionTarget?
    @Published private(set) var liveInsertionNotice: String?
    private let liveOverlay = LiveOverlayController()

    /// English Whisper is already strong locally, so cloud STT is reserved for Indic modes.
    var usesCloudForCurrentMode: Bool {
        transcriptionProvider == .beta
    }

    var hasCloudSession: Bool {
        (betaSessionExpiresAt ?? .distantPast) > Date() && !cloudUsername.isEmpty
    }

    var activeProviderName: String {
        usesCloudForCurrentMode ? "Vaani Cloud (beta)" : "Local Whisper"
    }

    init() {
        let saved = UserDefaults.standard.string(forKey: "outputMode")
        outputMode = OutputMode(rawValue: saved ?? "") ?? .gujarati
        let savedProvider = UserDefaults.standard.string(forKey: "transcriptionProvider")
        transcriptionProvider = TranscriptionProvider(rawValue: savedProvider ?? "") ?? .local
        let isCurrentCloudSession = UserDefaults.standard.string(forKey: "cloudSessionEndpoint") == betaAPIEndpoint
        betaSessionExpiresAt = isCurrentCloudSession ? UserDefaults.standard.object(forKey: "cloudAccountExpiry") as? Date : nil
        cloudUsername = isCurrentCloudSession ? UserDefaults.standard.string(forKey: "cloudUsername") ?? "" : ""
        UserDefaults.standard.removeObject(forKey: "betaAPIEndpoint")
        useLivePreview = UserDefaults.standard.bool(forKey: "useLivePreview")
        typeWhileSpeaking = UserDefaults.standard.bool(forKey: "typeWhileSpeaking")
        personalDictionary = UserDefaults.standard.stringArray(forKey: "personalDictionary") ?? []
        history = Self.loadHistory()
        let savedShortcut = UserDefaults.standard.string(forKey: "shortcut")
        shortcut = savedShortcut.flatMap(Hotkey.init(identifier:)) ?? .defaultShortcut
        refreshPermissions()
        hotkeyMonitor = HotkeyMonitor(onPress: { [weak self] in
            Task { @MainActor in self?.startRecording() }
        }, onRelease: { [weak self] in
            Task { @MainActor in await self?.stopAndTranscribe() }
        })
        registerShortcut(shortcut)
    }

    func beginShortcutCapture() {
        guard !isRecording, !isProcessing, !isTestingMicrophone, !isCapturingShortcut else { return }
        hotkeyMonitor?.stop()
        isCapturingShortcut = true
        shortcutMessage = "Press Control, Option, or Command with a key. Press Escape to cancel."
        shortcutCapture = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            if event.isARepeat { return nil }
            if event.keyCode == 53 && event.modifierFlags.intersection(Hotkey.supportedModifiers).isEmpty {
                self.cancelShortcutCapture()
            } else if let candidate = Hotkey(event: event) {
                self.endShortcutCapture()
                self.registerShortcut(candidate)
            } else {
                self.shortcutMessage = "Choose Control, Option, or Command together with a key."
            }
            return nil
        }
        if shortcutCapture == nil { cancelShortcutCapture() }
    }

    func cancelShortcutCapture() {
        guard isCapturingShortcut else { return }
        endShortcutCapture()
        registerShortcut(shortcut)
    }

    func resetShortcut() {
        guard !isRecording, !isProcessing, !isTestingMicrophone else { return }
        endShortcutCapture()
        registerShortcut(.defaultShortcut)
    }

    private func endShortcutCapture() {
        if let shortcutCapture { NSEvent.removeMonitor(shortcutCapture) }
        shortcutCapture = nil
        isCapturingShortcut = false
    }

    private func registerShortcut(_ candidate: Hotkey) {
        guard let hotkeyMonitor else { return }
        if hotkeyMonitor.start(candidate) == noErr {
            shortcut = candidate
            UserDefaults.standard.set(candidate.identifier, forKey: "shortcut")
            shortcutMessage = nil
        } else {
            let restored = candidate.identifier != shortcut.identifier && hotkeyMonitor.start(shortcut) == noErr
            shortcutMessage = restored
                ? "\(candidate.displayName) is unavailable. Still using \(shortcut.displayName)."
                : "\(candidate.displayName) is unavailable. Choose another shortcut."
        }
    }

    func refreshPermissions() {
        microphones = AudioRecorder.inputs
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: microphonePermission = .granted
        case .notDetermined: microphonePermission = .unknown
        default: microphonePermission = .denied
        }
        refreshAccessibility()
    }

    func refreshAccessibility() {
        let permission: PermissionState = AXIsProcessTrusted() ? .granted : .denied
        if permission != accessibilityPermission { accessibilityPermission = permission }
    }

    func revealRunningApp() {
        NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
    }

    func requestMicrophone() {
        refreshPermissions()
        guard microphonePermission == .unknown else {
            if microphonePermission == .denied {
                openPrivacySettings("Privacy_Microphone")
            }
            return
        }
        NSApp.activate(ignoringOtherApps: true)
        status = "Requesting microphone permission…"
        AVCaptureDevice.requestAccess(for: .audio) { [weak self] _ in
            Task { @MainActor in
                self?.refreshPermissions()
                self?.status = self?.microphonePermission == .granted ? "Microphone ready" : "Microphone access was not granted"
            }
        }
    }

    func requestAccessibility() {
        refreshPermissions()
        guard accessibilityPermission != .granted else { return }
        status = "Approve Vaani in System Settings, then return here"
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        if !AXIsProcessTrustedWithOptions([key: true] as CFDictionary) {
            openPrivacySettings("Privacy_Accessibility")
        }
        refreshPermissions()
    }

    private func openPrivacySettings(_ pane: String) {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)") else { return }
        NSWorkspace.shared.open(url)
    }

    func startRecording() {
        guard !isRecording, !isProcessing, !isTestingMicrophone, !isCapturingShortcut else { return }
        refreshAccessibility()
        guard microphonePermission == .granted else {
            status = "Allow microphone access first"
            if microphonePermission == .unknown { requestMicrophone() }
            return
        }
        do {
            dictationSessionID = UUID()
            let sessionID = dictationSessionID
            dictationError = nil
            liveInsertionNotice = nil
            liveFallbackTarget = LiveInsertionTarget.capture()
            microphoneLevel = 0
            if usesCloudForCurrentMode && !hasCloudSession {
                throw VaaniBetaError.service(status: 401, message: "")
            }
            let signal = signalHandler(sessionID: sessionID)
            let captureFailure: (String) -> Void = { [weak self] message in
                Task { @MainActor in
                    guard let self, self.dictationSessionID == sessionID else { return }
                    self.abortDictation(message)
                }
            }
            recordingOutputMode = outputMode
            // Whisper runs only after release, so it has no partial text to display. Always
            // clear the previous session first; the overlay will correctly say Listening…
            // instead of showing a stale Sarvam result during local English recording.
            liveTranscript = ""
            if useLivePreview && usesCloudForCurrentMode {
                liveUpdateTask?.cancel(); liveUpdateTask = nil
                livePresentation = LiveTranscriptPresentation()
                liveComposition = liveFallbackTarget?.prefersPaste == true ? nil : LiveTextComposition.begin()
                if liveComposition == nil {
                    liveInsertionNotice = !AXIsProcessTrusted()
                        ? "Enable Vaani in System Settings → Privacy & Security → Accessibility to insert text."
                        : liveFallbackTarget != nil
                        ? "This editor supports insertion on release, not live replacement."
                        : "Preview only — focus an editable field and check Accessibility permission."
                }
                let streamer = LiveSarvamStreaming(onTranscript: { [weak self] text, isFinal in
                    guard self?.dictationSessionID == sessionID else { return }
                    self?.acceptLiveTranscript(text, isFinal: isFinal)
                }, onError: { [weak self] error in
                    guard self?.dictationSessionID == sessionID else { return }
                    self?.abortDictation(error)
                })
                try streamer.start(outputMode: outputMode, endpoint: betaAPIEndpoint)
                liveStreamer = streamer
                try recorder.start(deviceID: microphoneID, onPCMChunk: { [weak streamer] chunk in streamer?.send(chunk) }, onError: captureFailure, onSignal: signal)
            } else {
                try recorder.start(deviceID: microphoneID, onError: captureFailure, onSignal: signal)
            }
            microphoneName = recorder.deviceName
            isRecording = true
            isProcessing = false
            liveOverlay.show(appState: self)
            recordingStartedAt = Date()
            status = liveStreamer == nil ? "Recording… release \(shortcut.displayName) to transcribe" : "Live dictation — speak now (2-minute limit)"
        } catch {
            liveStreamer?.cancel(); liveStreamer = nil
            recorder.cancel()
            isRecording = false; isProcessing = false
            dictationError = error.localizedDescription
            status = "Could not start dictation: \(error.localizedDescription)"
            liveOverlay.show(appState: self)
            dismissOverlayAfterDelay(3)
        }
    }

    private func signalHandler(sessionID: UUID) -> (MicrophoneSignal) -> Void {
        { [weak self] signal in
            Task { @MainActor in
                guard let self, self.dictationSessionID == sessionID, self.isRecording || self.isTestingMicrophone else { return }
                self.microphoneName = signal.device
                self.microphoneLevel = signal.level
            }
        }
    }

    func testMicrophone() {
        guard !isRecording, !isProcessing, !isTestingMicrophone else { return }
        refreshPermissions()
        guard microphonePermission == .granted else { requestMicrophone(); return }
        dictationSessionID = UUID()
        let sessionID = dictationSessionID
        microphoneLevel = 0
        microphoneTestResult = "Speak for five seconds. Audio stays on this Mac and is discarded."
        isTestingMicrophone = true
        do {
            try recorder.start(deviceID: microphoneID, onPCMChunk: { _ in }, onError: { [weak self] message in
                Task { @MainActor in
                    guard let self, self.dictationSessionID == sessionID, self.isTestingMicrophone else { return }
                    self.stopMicrophoneTest()
                    self.microphoneTestResult = message
                }
            }, onSignal: signalHandler(sessionID: sessionID))
            microphoneName = recorder.deviceName
            microphoneTestTask = Task { [weak self] in
                do { try await Task.sleep(nanoseconds: 5_000_000_000) } catch { return }
                self?.stopMicrophoneTest()
            }
        } catch {
            recorder.cancel(); isTestingMicrophone = false
            microphoneTestResult = error.localizedDescription
        }
    }

    func stopMicrophoneTest() {
        guard isTestingMicrophone else { return }
        microphoneTestTask?.cancel(); microphoneTestTask = nil
        do {
            _ = try recorder.stop()
            microphoneTestResult = "Audio received from \(microphoneName). The input and transcription conversion are working."
        } catch { microphoneTestResult = error.localizedDescription }
        isTestingMicrophone = false
        microphoneLevel = 0
    }

    /// Failure is not a successful key release. Do not finalize a dead socket or
    /// let recorder.stop() replace the original connection error with no-audio.
    private func abortDictation(_ message: String) {
        dictationError = message
        status = message
        liveUpdateTask?.cancel(); liveUpdateTask = nil
        liveStreamer?.cancel()
        if !isProcessing { liveStreamer = nil; liveFallbackTarget = nil }
        recorder.cancel()
        isRecording = false
        recordingStartedAt = nil
        if !liveTranscript.isEmpty { lastOutput = liveTranscript }
        liveOverlay.show(appState: self)
        dismissOverlayAfterDelay(3)
    }

    func stopAndTranscribe() async {
        guard isRecording else {
            if dictationError != nil && !isProcessing { liveOverlay.hide() }
            return
        }
        isRecording = false
        isProcessing = true
        let recordingDuration = max(0, Date().timeIntervalSince(recordingStartedAt ?? Date()))
        recordingStartedAt = nil
        let liveRun = liveStreamer != nil
        let sessionID = dictationSessionID
        let outputMode = recordingOutputMode ?? self.outputMode
        defer {
            liveUpdateTask?.cancel(); liveUpdateTask = nil
            liveStreamer?.cancel(); liveStreamer = nil; liveComposition = nil
            liveFallbackTarget = nil
            recordingOutputMode = nil; isProcessing = false
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
                guard let self, self.dictationSessionID == sessionID,
                      !self.isRecording, !self.isProcessing else { return }
                self.liveOverlay.hide()
            }
        }
        status = liveRun ? "Finalizing live transcript…" : (usesCloudForCurrentMode ? "Transcribing with Vaani Cloud…" : "Transcribing locally…")
        do {
            let audioURL = try recorder.stop()
            defer { try? FileManager.default.removeItem(at: audioURL) }
            let transcript: Transcript
            if let liveStreamer {
                let finalText = try await liveStreamer.finish()
                self.liveStreamer = nil
                transcript = Transcript(text: finalText, language: outputMode.whisperLanguage)
            } else if usesCloudForCurrentMode {
                transcript = try await VaaniBetaTranscriber().transcribe(audioAt: audioURL, outputMode: outputMode, endpoint: betaAPIEndpoint)
            } else {
                let transcriber = outputMode.usesGujaratiEngine ? gujaratiTranscriber : whisperTranscriber
                transcript = try await transcriber.transcribe(audioAt: audioURL, languageHint: outputMode.whisperLanguage)
            }
            lastTranscript = transcript.text
            var output = usesCloudForCurrentMode
                ? transcript.text
                : OutputFormatter.format(transcript, mode: outputMode)
            // Sarvam realtime partial/final events can be native script even for a translit
            // request. Format streamed text locally so the preview always matches the picker.
            if liveRun { output = livePresentation.committed }
            lastOutput = output
            guard !output.isEmpty else {
                dictationError = "Audio was captured from \(microphoneName), but no completed transcript was returned. Try a longer phrase and check the microphone level."
                status = dictationError!
                return
            }
            let method: String
            if liveRun, let composition = liveComposition, composition.replace(with: output, committedUTF16Length: output.utf16.count) {
                method = "live Accessibility composition"
            } else if liveRun, liveComposition?.hasWrittenText != true, let target = liveFallbackTarget, inserter.paste(output, into: target) {
                method = "compatible paste"
            } else if liveRun {
                method = "live preview — copy from History"
            } else {
                method = liveFallbackTarget.map { inserter.paste(output, into: $0) } == true
                    ? "compatible paste" : "live preview — copy from History"
            }
            liveComposition = nil
            liveFallbackTarget = nil
            history.insert(DictationRecord(
                id: UUID(), text: output, mode: outputMode.rawValue,
                provider: activeProviderName, date: Date(), duration: recordingDuration
            ), at: 0)
            if history.count > 100 { history.removeLast(history.count - 100) }
            status = method == "live preview — copy from History" ? "Live dictation saved — copy from History" : "Inserted via \(usesCloudForCurrentMode ? "Vaani Cloud" : "local Whisper") using \(method)"
        } catch {
            dictationError = error.localizedDescription
            if liveRun { lastOutput = liveTranscript }
            status = error.localizedDescription
        }
        // Keep the final result visible briefly so the bottom bar feels conclusive,
        // rather than vanishing the moment the key is released.
    }

    func dismissDictationOverlay() { liveOverlay.hide() }

    private func dismissOverlayAfterDelay(_ delay: TimeInterval) {
        let sessionID = dictationSessionID
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self, self.dictationSessionID == sessionID, !self.isRecording, !self.isProcessing else { return }
            self.liveOverlay.hide()
        }
    }

    func signInToCloud(username: String, password: String, create: Bool) async throws {
        let expiry = try await VaaniBetaTranscriber().startSession(endpoint: betaAPIEndpoint, username: username, password: password, create: create)
        betaSessionExpiresAt = expiry
        cloudUsername = username.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        UserDefaults.standard.set(expiry, forKey: "cloudAccountExpiry")
        UserDefaults.standard.set(cloudUsername, forKey: "cloudUsername")
        UserDefaults.standard.set(betaAPIEndpoint, forKey: "cloudSessionEndpoint")
        transcriptionProvider = .beta
    }

    func refreshCloudUsage() async throws {
        let expiry = betaSessionExpiresAt
        let usage = try await VaaniBetaTranscriber().usage(endpoint: betaAPIEndpoint)
        if expiry == betaSessionExpiresAt && hasCloudSession { cloudUsage = usage }
    }

    func signOutOfCloud() {
        VaaniBetaTranscriber.signOut(endpoint: betaAPIEndpoint)
        transcriptionProvider = .local
        betaSessionExpiresAt = nil
        cloudUsername = ""
        cloudUsage = nil
        for key in ["cloudAccountExpiry", "cloudUsername", "cloudSessionEndpoint"] {
            UserDefaults.standard.removeObject(forKey: key)
        }
    }

    func addDictionaryTerm(_ rawTerm: String) {
        let term = rawTerm.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else { return }
        guard term.count <= 64 else {
            status = "Dictionary terms must be 64 characters or fewer"
            return
        }
        guard !personalDictionary.contains(where: { $0.caseInsensitiveCompare(term) == .orderedSame }) else { return }
        guard personalDictionary.count < 42 else {
            status = "Dictionary is full (42 custom terms)"
            return
        }
        personalDictionary.append(term)
        personalDictionary.sort { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
        status = "Added \(term) to your dictionary"
    }

    func removeDictionaryTerm(_ term: String) {
        personalDictionary.removeAll { $0 == term }
    }

    private func acceptLiveTranscript(_ rawText: String, isFinal: Bool) {
        let outputMode = recordingOutputMode ?? self.outputMode
        let display = OutputFormatter.format(Transcript(text: rawText, language: outputMode.whisperLanguage), mode: outputMode)
        livePresentation.receive(display, isFinal: isFinal)
        if liveTranscript != livePresentation.preview { liveTranscript = livePresentation.preview }
        if isFinal {
            liveUpdateTask?.cancel(); liveUpdateTask = nil
            renderLiveText()
        } else if liveUpdateTask == nil {
            // Coalesce rather than debounce: continuous partials cannot postpone
            // rendering indefinitely. Romanized output gets more settling time.
            let delay: UInt64 = (outputMode == .gujlish || outputMode == .hinglish) ? 250_000_000 : 120_000_000
            liveUpdateTask = Task { [weak self] in
                do { try await Task.sleep(nanoseconds: delay) } catch { return }
                guard let self else { return }
                self.liveUpdateTask = nil
                self.renderLiveText()
            }
        }
    }

    private func renderLiveText() {
        let mode = recordingOutputMode ?? outputMode
        let display = livePresentation.editorText(holdLastWord: mode == .gujlish || mode == .hinglish)
        if let composition = liveComposition,
           !composition.replace(with: display, committedUTF16Length: livePresentation.committed.utf16.count) {
            if composition.hasWrittenText { liveFallbackTarget = nil }
            liveComposition = nil
            liveInsertionNotice = liveFallbackTarget?.isUnchanged == true
                ? "Text will be pasted when you release the shortcut."
                : "Insertion paused because the field changed. Your result is available in History."
        }
    }

    func copyToClipboard(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        status = "Copied to clipboard"
    }

    func deleteHistory(_ record: DictationRecord) {
        history.removeAll { $0.id == record.id }
    }

    var totalWords: Int { history.reduce(0) { $0 + $1.wordCount } }
    var totalDuration: TimeInterval { history.reduce(0) { $0 + $1.duration } }
    var wordsPerMinute: Int {
        guard totalDuration > 1 else { return 0 }
        return Int((Double(totalWords) / totalDuration * 60).rounded())
    }
    var timeSaved: TimeInterval { max(0, Double(totalWords) / 40 * 60 - totalDuration) }

    private static func loadHistory() -> [DictationRecord] {
        guard let data = UserDefaults.standard.data(forKey: "dictationHistory"),
              let items = try? JSONDecoder().decode([DictationRecord].self, from: data) else { return [] }
        return items
    }

    private func saveHistory() {
        guard let data = try? JSONEncoder().encode(history) else { return }
        UserDefaults.standard.set(data, forKey: "dictationHistory")
    }

}
