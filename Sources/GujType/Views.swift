import SwiftUI

private let brand = Color(red: 0.98, green: 0.43, blue: 0.08)

struct MenuBarView: View {
    @EnvironmentObject var app: AppState
    @Environment(\.openWindow) private var openWindow
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) { Image(systemName: app.isRecording ? "waveform" : "waveform.badge.mic").foregroundStyle(brand).font(.title3); Text("Vaani").font(.headline); Spacer(); Circle().fill(app.isRecording ? .red : .green).frame(width: 8, height: 8) }
            Text(app.isRecording ? "Recording — release \(app.shortcut.displayName) to finish" : app.status).font(.caption).foregroundStyle(.secondary)
            HStack { Label(app.activeProviderName, systemImage: app.usesCloudForCurrentMode ? "cloud.fill" : "laptopcomputer"); Spacer(); Text(app.outputMode.rawValue) }.font(.caption).foregroundStyle(.secondary)
            if !app.lastOutput.isEmpty { Divider(); Text(app.lastOutput).lineLimit(3).textSelection(.enabled); Button("Copy latest") { app.copyToClipboard(app.lastOutput) } }
            Divider()
            Button("Open Vaani") { NSApp.activate(ignoringOtherApps: true); openWindow(id: "settings") }
            Button("Quit Vaani") { NSApp.terminate(nil) }.keyboardShortcut("q")
        }.padding(14).frame(width: 340).onAppear { app.refreshPermissions() }
    }
}

private enum DashboardPage: String, CaseIterable, Identifiable {
    case home = "Home", setup = "Setup", insights = "Insights", dictionary = "Dictionary", settings = "Settings"
    var id: String { rawValue }
    var icon: String { switch self { case .home: "house.fill"; case .setup: "checklist"; case .insights: "chart.bar.xaxis"; case .dictionary: "text.book.closed.fill"; case .settings: "gearshape.fill" } }
}

struct SettingsView: View {
    @EnvironmentObject var app: AppState
    @AppStorage("didFinishVaaniSetup") private var didFinishSetup = false
    @State private var page: DashboardPage = .home

    var body: some View {
        HStack(spacing: 0) {
            Sidebar(page: $page); Divider()
            Group {
                switch page {
                case .home: HomePage(openSetup: { page = .setup })
                case .setup:
                    SetupPage {
                        didFinishSetup = true
                        page = .home
                    }
                case .insights: InsightsPage()
                case .dictionary: DictionaryPage()
                case .settings: SettingsPage()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(28)
            .background(Color(nsColor: .windowBackgroundColor))
        }
        .frame(minWidth: 840, minHeight: 600)
        .preferredColorScheme(.dark)
        .onAppear {
            app.refreshPermissions()
            if !didFinishSetup { page = .setup }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            app.refreshPermissions()
        }
    }
}

private struct Sidebar: View {
    @Binding var page: DashboardPage
    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 10) { ZStack { RoundedRectangle(cornerRadius: 9).fill(brand.opacity(0.16)); Image(systemName: "waveform").foregroundStyle(brand) }.frame(width: 34, height: 34); Text("Vaani").font(.title3.weight(.bold)) }.padding(.bottom, 26)
            ForEach(DashboardPage.allCases) { item in Button { page = item } label: { Label(item.rawValue, systemImage: item.icon).font(.body.weight(.medium)).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 12).padding(.vertical, 10).background(page == item ? brand.opacity(0.17) : .clear, in: RoundedRectangle(cornerRadius: 9)).foregroundStyle(page == item ? brand : .primary) }.buttonStyle(.plain) }
            Spacer()
            Label("Private by design", systemImage: "lock.fill").font(.caption).foregroundStyle(.secondary)
            Text("Your dictation history stays on this Mac.").font(.caption2).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }.padding(20).frame(width: 218, alignment: .leading).background(Color(nsColor: .underPageBackgroundColor))
    }
}

private struct HomePage: View {
    @EnvironmentObject var app: AppState
    let openSetup: () -> Void
    var body: some View { ScrollView { VStack(alignment: .leading, spacing: 24) {
        HStack(alignment: .top) { VStack(alignment: .leading, spacing: 6) { Text("Speak naturally. Type anywhere.").font(.system(size: 31, weight: .bold)); Text("Hold \(app.shortcut.displayName), speak, and release. Vaani writes into your focused app.").foregroundStyle(.secondary) }; Spacer(); StatusPill() }
        if app.microphonePermission != .granted || app.accessibilityPermission != .granted {
            SettingsCard(title: "Finish setting up Vaani", subtitle: "Check permissions for recording and typing into other apps.") {
                Button("Open Setup", action: openSetup)
            }
        }
        HStack(alignment: .top, spacing: 18) { DictationStudio().frame(maxWidth: .infinity); TodayCard().frame(width: 230) }
        HStack { Text("Recent dictations").font(.title3.weight(.bold)); Spacer(); Text("Stored locally").font(.caption).foregroundStyle(.secondary) }
        RecentList(records: Array(app.history.prefix(5)))
    } }.scrollIndicators(.hidden) }
}

private struct StatusPill: View { @EnvironmentObject var app: AppState
    var body: some View { Label(app.isRecording ? "Listening" : app.activeProviderName, systemImage: app.isRecording ? "waveform" : (app.usesCloudForCurrentMode ? "cloud.fill" : "laptopcomputer")).font(.caption.weight(.semibold)).foregroundStyle(app.isRecording ? .red : brand).padding(.horizontal, 11).padding(.vertical, 7).background((app.isRecording ? Color.red : brand).opacity(0.13), in: Capsule()) }
}

private struct DictationStudio: View { @EnvironmentObject var app: AppState
    var body: some View { VStack(alignment: .leading, spacing: 17) {
        HStack { Label("Try Vaani", systemImage: "mic.fill").font(.headline); Spacer(); Text(app.outputMode.rawValue).font(.caption.weight(.semibold)).padding(.horizontal, 9).padding(.vertical, 5).background(.white.opacity(0.13), in: Capsule()) }
        Text(app.isRecording ? (app.liveTranscript.isEmpty ? "Listening… speak naturally." : app.liveTranscript) : "Hold \(app.shortcut.displayName) anywhere to dictate.").font(.title3.weight(.semibold))
        Text(app.isRecording ? "Release the shortcut when you are done. Your words will appear below." : "Use this space to review your latest result before you share it anywhere.").foregroundStyle(.white.opacity(0.78))
        HStack(alignment: .top, spacing: 12) { Image(systemName: app.isRecording ? "waveform" : "text.cursor").font(.title2).frame(width: 24).foregroundStyle(.white); Text(app.lastOutput.isEmpty ? "Your latest dictation will appear here…" : app.lastOutput).frame(maxWidth: .infinity, minHeight: 54, alignment: .topLeading).foregroundStyle(app.lastOutput.isEmpty ? .white.opacity(0.55) : .white).textSelection(.enabled); if !app.lastOutput.isEmpty { Button { app.copyToClipboard(app.lastOutput) } label: { Image(systemName: "doc.on.doc") }.buttonStyle(.borderless).foregroundStyle(.white) } }.padding(15).background(.black.opacity(0.16), in: RoundedRectangle(cornerRadius: 13))
    }.padding(23).foregroundStyle(.white).background(LinearGradient(colors: [Color(red: 0.28, green: 0.10, blue: 0.02), Color(red: 0.86, green: 0.30, blue: 0.02)], startPoint: .topLeading, endPoint: .bottomTrailing), in: RoundedRectangle(cornerRadius: 22)) }
}

private struct TodayCard: View { @EnvironmentObject var app: AppState
    var body: some View { VStack(alignment: .leading, spacing: 16) { Text("Today").font(.headline); Metric(value: "\(app.totalWords)", label: "words dictated"); Metric(value: app.wordsPerMinute == 0 ? "—" : "\(app.wordsPerMinute)", label: "words / min"); Metric(value: "\(app.history.count)", label: "dictations"); Metric(value: compactTime(app.timeSaved), label: "saved vs typing") }.padding(20).background(.quaternary, in: RoundedRectangle(cornerRadius: 20)).overlay(RoundedRectangle(cornerRadius: 20).stroke(.white.opacity(0.07))) }
}
private struct Metric: View { let value: String; let label: String; var body: some View { HStack(alignment: .firstTextBaseline, spacing: 6) { Text(value).font(.title2.weight(.bold)); Text(label).font(.caption).foregroundStyle(.secondary) } } }

private struct RecentList: View { let records: [DictationRecord]; @EnvironmentObject var app: AppState
    var body: some View { VStack(spacing: 0) { if records.isEmpty { EmptyState(icon: "waveform", title: "No dictations yet", message: "Your completed dictations will be saved here on this Mac.").frame(maxWidth: .infinity).padding(36) } else { ForEach(records) { record in HStack(spacing: 14) { Text(record.date, format: .dateTime.hour().minute()).font(.caption.monospacedDigit()).foregroundStyle(.secondary).frame(width: 50, alignment: .leading); VStack(alignment: .leading, spacing: 3) { Text(record.text).lineLimit(2); Text("\(record.mode) · \(record.provider)").font(.caption).foregroundStyle(.secondary) }; Spacer(); Button { app.copyToClipboard(record.text) } label: { Image(systemName: "doc.on.doc") }.buttonStyle(.borderless); Button { app.deleteHistory(record) } label: { Image(systemName: "trash") }.buttonStyle(.borderless).foregroundStyle(.secondary) }.padding(.vertical, 13); if record.id != records.last?.id { Divider() } } } }.padding(.horizontal, 16).background(.quaternary, in: RoundedRectangle(cornerRadius: 18)).overlay(RoundedRectangle(cornerRadius: 18).stroke(.white.opacity(0.07))) }
}

private struct InsightsPage: View { @EnvironmentObject var app: AppState
    var body: some View { VStack(alignment: .leading, spacing: 24) { Text("Your voice, in numbers").font(.system(size: 31, weight: .bold)); Text("A local view of your Vaani activity. Nothing is synced or shared.").foregroundStyle(.secondary); VStack(alignment: .leading, spacing: 8) { Text("Time saved").font(.headline); Text(compactTime(app.timeSaved)).font(.system(size: 48, weight: .bold)).foregroundStyle(brand); Text("Based on 40 words per minute typing speed.").foregroundStyle(.secondary) }.padding(25).frame(maxWidth: .infinity, alignment: .leading).background(brand.opacity(0.12), in: RoundedRectangle(cornerRadius: 22)); HStack(spacing: 14) { InsightStat(title: "Words dictated", value: "\(app.totalWords)", icon: "textformat"); InsightStat(title: "Dictations", value: "\(app.history.count)", icon: "waveform"); InsightStat(title: "Time speaking", value: compactTime(app.totalDuration), icon: "clock"); InsightStat(title: "Speaking pace", value: app.wordsPerMinute == 0 ? "—" : "\(app.wordsPerMinute) wpm", icon: "speedometer") }; Spacer() } }
}
private struct InsightStat: View { let title: String; let value: String; let icon: String; var body: some View { VStack(alignment: .leading, spacing: 13) { Image(systemName: icon).foregroundStyle(brand); Text(title).font(.caption).foregroundStyle(.secondary); Text(value).font(.title2.weight(.bold)) }.padding(18).frame(maxWidth: .infinity, alignment: .leading).background(.quaternary, in: RoundedRectangle(cornerRadius: 16)) } }

private struct DictionaryPage: View { @EnvironmentObject var app: AppState; @State private var term = ""
    var body: some View { VStack(alignment: .leading, spacing: 24) { Text("Personal dictionary").font(.system(size: 31, weight: .bold)); Text("Names, companies and jargon Vaani should spell your way.").foregroundStyle(.secondary); HStack { TextField("e.g. Akash Patel, Vaani, Ahmedabad", text: $term).textFieldStyle(.roundedBorder); Button("Add term") { app.addDictionaryTerm(term); term = "" }.buttonStyle(.borderedProminent).tint(brand).disabled(term.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) }; Text("Saved only on this Mac.").font(.caption).foregroundStyle(.secondary); if app.personalDictionary.isEmpty { EmptyState(icon: "text.badge.plus", title: "Make Vaani yours", message: "Add people, businesses, places, and product terms you say often.") } else { FlowLayout(items: app.personalDictionary) { word in HStack(spacing: 7) { Text(word); Button { app.removeDictionaryTerm(word) } label: { Image(systemName: "xmark.circle.fill") }.buttonStyle(.borderless).foregroundStyle(.secondary) }.padding(.horizontal, 11).padding(.vertical, 8).background(.quaternary, in: Capsule()) } }; Spacer() } }
}

private struct SetupPage: View {
    @EnvironmentObject var app: AppState
    let finish: () -> Void

    private var permissionsReady: Bool {
        app.microphonePermission == .granted && app.accessibilityPermission == .granted
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 8) {
                    Image(systemName: "waveform")
                        .font(.system(size: 26, weight: .semibold))
                        .foregroundStyle(brand)
                    Text("Set up Vaani").font(.largeTitle.weight(.bold))
                    Text("Speak in Gujarati, Hindi, or English and type into the app you’re using.")
                        .foregroundStyle(.secondary)
                }
                PermissionControls()
                ShortcutSettingsCard()
                if app.microphonePermission == .granted {
                    MicrophoneSettingsCard()
                }
                CloudConnectionCard()
                DisclosureGroup("Use Vaani offline") {
                    Text("Offline dictation requires a separately installed engine and voice model.")
                        .foregroundStyle(.secondary)
                    Link("Local setup instructions", destination: URL(string: "https://github.com/Akash-035/vaani#add-the-local-transcription-engine")!)
                }
                HStack {
                    Text("Hold \(app.shortcut.displayName) to speak, then release to transcribe.")
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button(permissionsReady ? "Go to Home" : "Continue Later", action: finish)
                        .buttonStyle(.borderedProminent)
                        .tint(brand)
                }
                .padding(.vertical, 4)
            }
        }
    }
}

private struct PermissionControls: View {
    @EnvironmentObject var app: AppState

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Permissions").font(.headline)
            SettingsCard(
                title: "Microphone",
                subtitle: app.microphonePermission == .denied
                    ? "Turn on Vaani in System Settings → Privacy & Security → Microphone, then return here."
                    : "Allows Vaani to record when you hold the dictation shortcut or start a microphone test."
            ) {
                if app.microphonePermission == .granted {
                    grantedLabel
                } else {
                    Button(app.microphonePermission == .denied ? "Open Microphone Settings" : "Allow Microphone") {
                        app.requestMicrophone()
                    }
                }
            }
            SettingsCard(
                title: "Accessibility",
                subtitle: "Lets Vaani insert text into your focused app. Turn on Vaani in System Settings → Privacy & Security → Accessibility."
            ) {
                if app.accessibilityPermission == .granted {
                    grantedLabel
                } else {
                    Button("Open Accessibility Settings") { app.requestAccessibility() }
                }
            }
            if app.accessibilityPermission != .granted {
                Text("Already enabled? Quit Vaani, remove the old Vaani entry from Accessibility, then add the copy you intend to open with +. Keep that copy in Applications and reopen it after granting access.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            HStack {
                Button("Refresh Permissions") { app.refreshPermissions() }
                if app.accessibilityPermission != .granted {
                    Button("Show This Copy in Finder") { app.revealRunningApp() }
                }
            }
        }
        .onReceive(Timer.publish(every: 1, on: .main, in: .common).autoconnect()) { _ in
            app.refreshAccessibility()
        }
    }

    private var grantedLabel: some View {
        Label("Granted", systemImage: "checkmark.circle.fill")
            .foregroundStyle(.green)
    }
}

private struct ShortcutSettingsCard: View {
    @EnvironmentObject var app: AppState

    var body: some View {
        SettingsCard(
            title: "Dictation shortcut",
            subtitle: app.shortcutMessage ?? "Hold to talk and release to transcribe."
        ) {
            HStack(spacing: 10) {
                Text(app.shortcut.displayName).font(.body.monospaced())
                if app.isCapturingShortcut {
                    Button("Cancel") { app.cancelShortcutCapture() }
                } else {
                    Button("Change Shortcut") { app.beginShortcutCapture() }
                    if app.shortcut != .defaultShortcut {
                        Button("Reset") { app.resetShortcut() }
                    }
                }
            }
            .disabled(app.isRecording || app.isProcessing || app.isTestingMicrophone)
        }
        .onDisappear { app.cancelShortcutCapture() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in
            app.cancelShortcutCapture()
        }
    }
}

private struct CloudConnectionCard: View {
    @EnvironmentObject var app: AppState
    @State private var showAccount = false
    @State private var message = ""

    var body: some View {
        SettingsCard(
            title: "Cloud dictation",
            subtitle: app.hasCloudSession
                ? "Signed in as \(app.cloudUsername)"
                : "Dictate right away without installing a voice model. Audio is sent to Vaani’s transcription service."
        ) {
            if app.hasCloudSession {
                VStack(alignment: .trailing, spacing: 8) {
                    if let usage = app.cloudUsage {
                        Text("\(usage.today) of \(usage.dailyLimit) dictations used today")
                            .font(.caption)
                    }
                    HStack {
                        Button("Refresh Usage") { Task { await loadUsage() } }
                        Button("Sign Out") { app.signOutOfCloud(); message = "" }
                    }
                    if !message.isEmpty { Text(message).font(.caption).foregroundStyle(.secondary) }
                }
            } else {
                Button(app.cloudUsername.isEmpty ? "Enable Cloud Dictation" : "Sign In Again") {
                    showAccount = true
                }
                .buttonStyle(.borderedProminent)
                .tint(brand)
            }
        }
        .disabled(app.isRecording || app.isProcessing)
        .sheet(isPresented: $showAccount) {
            CloudAccountSheet(existingUsername: app.cloudUsername)
        }
        .task(id: app.betaSessionExpiresAt) {
            if app.hasCloudSession { await loadUsage() }
        }
    }

    private func loadUsage() async {
        do { try await app.refreshCloudUsage(); message = "" }
        catch { message = "Couldn’t refresh usage. Try again." }
    }
}

private struct CloudAccountSheet: View {
    @EnvironmentObject var app: AppState
    @Environment(\.dismiss) private var dismiss
    @State private var username: String
    @State private var password = ""
    @State private var create: Bool
    @State private var isConnecting = false
    @State private var errorMessage: String?
    @FocusState private var usernameFocused: Bool

    init(existingUsername: String) {
        _username = State(initialValue: existingUsername)
        _create = State(initialValue: existingUsername.isEmpty)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Label("Vaani Cloud", systemImage: "cloud").foregroundStyle(brand)
            Text(create ? "Set up cloud dictation" : "Welcome back")
                .font(.title.weight(.semibold))
            Text(create
                 ? "Choose a username and password to keep track of your daily dictations."
                 : "Sign in to use cloud dictation on this Mac.")
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 8) {
                TextField("Username", text: $username)
                    .focused($usernameFocused)
                    .accessibilityLabel("Username")
                SecureField("Password", text: $password)
                    .accessibilityLabel("Password")
                if create {
                    Text("Use at least 12 characters for your password.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .textFieldStyle(.roundedBorder)
            .disabled(isConnecting)
            if let errorMessage {
                Text(errorMessage).font(.callout).foregroundStyle(.red)
            }
            HStack {
                Button(create ? "I already have an account" : "Create an account") {
                    create.toggle()
                    errorMessage = nil
                    password = ""
                }
                .buttonStyle(.link)
                Spacer()
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(isConnecting ? "Connecting…" : create ? "Create Account" : "Sign In", action: submit)
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
                    .tint(brand)
                    .disabled(isConnecting || username.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
                              (create ? password.count < 12 : password.isEmpty))
            }
            .disabled(isConnecting)
        }
        .padding(28)
        .frame(width: 500)
        .interactiveDismissDisabled(isConnecting)
        .onAppear { usernameFocused = true }
    }

    private func submit() {
        isConnecting = true
        errorMessage = nil
        Task {
            defer { isConnecting = false; password = "" }
            do {
                try await app.signInToCloud(username: username, password: password, create: create)
                dismiss()
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }
}

private struct MicrophoneSettingsCard: View {
    @EnvironmentObject var app: AppState
    var body: some View {
        SettingsCard(title: "Microphone input", subtitle: "Select your voice source. Virtual inputs such as Camo need their source device connected and unmuted.") {
            VStack(alignment: .leading, spacing: 8) {
                Picker("Microphone", selection: $app.microphoneID) {
                    Text("System default").tag("")
                    ForEach(app.microphones) { Text($0.name).tag($0.id) }
                    if !app.microphoneID.isEmpty && !app.microphones.contains(where: { $0.id == app.microphoneID }) {
                        Text("Selected microphone disconnected").tag(app.microphoneID)
                    }
                }.disabled(app.isRecording || app.isProcessing || app.isTestingMicrophone)
                ProgressView(value: app.microphoneLevel).tint(.green).accessibilityLabel("Microphone input level")
                HStack {
                    Button(app.isTestingMicrophone ? "Stop test" : "Test microphone") {
                        if app.isTestingMicrophone { app.stopMicrophoneTest() } else { app.testMicrophone() }
                    }.disabled(app.isRecording || app.isProcessing)
                    Button("Refresh inputs") { app.refreshPermissions() }
                }
                Text(app.microphoneTestResult).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }.frame(width: 300)
        }.onAppear { app.refreshPermissions() }.onDisappear { app.stopMicrophoneTest() }
    }
}

private struct SettingsPage: View {
    @EnvironmentObject var app: AppState

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text("Settings").font(.largeTitle.weight(.bold))
                PermissionControls()
                MicrophoneSettingsCard()
                ShortcutSettingsCard()
                SettingsCard(title: "Language & output", subtitle: "Choose how the next dictation is written.") {
                    Picker("Output", selection: $app.outputMode) {
                        ForEach(OutputMode.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .labelsHidden()
                }
                CloudConnectionCard()
                SettingsCard(title: "Transcription provider", subtitle: "Local mode uses engines installed on this Mac. Vaani Cloud connects to the beta service.") {
                    Picker("Provider", selection: $app.transcriptionProvider) {
                        Text("Local on this Mac").tag(TranscriptionProvider.local)
                        if app.hasCloudSession || app.transcriptionProvider == .beta {
                            Text("Vaani Cloud").tag(TranscriptionProvider.beta)
                                .disabled(!app.hasCloudSession)
                        }
                    }
                    .labelsHidden()
                    .disabled(app.isRecording || app.isProcessing)
                }
                if app.transcriptionProvider == .beta {
                    SettingsCard(title: "Live dictation (experimental)", subtitle: "Words appear while you speak in compatible fields. Other fields use a live preview. Maximum 2 minutes.") {
                        Toggle("Live dictation", isOn: $app.useLivePreview)
                            .labelsHidden()
                            .disabled(app.isRecording || app.isProcessing)
                    }
                }
            }
        }
    }
}

private struct SettingsCard<Content: View>: View { let title: String; let subtitle: String; @ViewBuilder let content: Content; var body: some View { HStack(alignment: .center, spacing: 20) { VStack(alignment: .leading, spacing: 4) { Text(title).font(.headline); Text(subtitle).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }; Spacer(); content }.padding(18).background(.quaternary, in: RoundedRectangle(cornerRadius: 16)).overlay(RoundedRectangle(cornerRadius: 16).stroke(.white.opacity(0.07))) } }
private struct EmptyState: View { let icon: String; let title: String; let message: String; var body: some View { VStack(spacing: 9) { Image(systemName: icon).font(.title).foregroundStyle(brand); Text(title).font(.headline); Text(message).font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center) } } }
private struct FlowLayout<Item: Hashable, Content: View>: View { let items: [Item]; let content: (Item) -> Content; init(items: [Item], @ViewBuilder content: @escaping (Item) -> Content) { self.items = items; self.content = content }; var body: some View { LazyVGrid(columns: [GridItem(.adaptive(minimum: 130), spacing: 10)], alignment: .leading, spacing: 10) { ForEach(items, id: \.self) { content($0) } } } }
private func compactTime(_ seconds: TimeInterval) -> String { if seconds < 60 { return seconds < 1 ? "0 min" : "<1 min" }; return "\(Int(seconds / 60)) min" }
