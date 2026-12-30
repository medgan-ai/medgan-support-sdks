import MedGANSupport
import SwiftUI

@main
struct SupportSampleApp: App {
    var body: some Scene {
        WindowGroup {
            ContentView()
        }
    }
}

/// Reads the widget base and app key from Info.plist (filled from the xcconfig build settings).
enum SampleSettings {
    static func value(_ key: String) -> String {
        (Bundle.main.object(forInfoDictionaryKey: key) as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static var widgetBase: String { value("SupportWidgetBase") }
    static var appKey: String { value("SupportAppKey") }
}

struct ContentView: View {
    @State private var problem: String?
    @State private var ready = false
    @State private var chatOpen = false
    @State private var arabic = false
    @State private var signingIn = false
    @State private var token = ""
    @State private var signedIn = false
    @State private var lastEvent = "none"
    @State private var replies = 0

    var body: some View {
        NavigationView {
            Group {
                if ready {
                    home
                } else if let problem {
                    Text(problem)
                        .multilineTextAlignment(.center)
                        .padding(24)
                        .accessibilityIdentifier("sample.unconfigured")
                }
            }
            .navigationTitle("Support sample")
        }
        .navigationViewStyle(.stack)
        .onAppear(perform: configure)
        // The chat is the website widget's page, full screen. Its close button calls onClose.
        .fullScreenCover(isPresented: $chatOpen) {
            SupportChatView(onClose: { chatOpen = false })
        }
        .sheet(isPresented: $signingIn) { signIn }
    }

    private var home: some View {
        List {
            Section {
                Button("Open chat") { chatOpen = true }
                    .accessibilityIdentifier("sample.open")
                Button("Ask \"How long do refunds take?\"") {
                    MedGANSupport.send("How long do refunds take?")
                    chatOpen = true
                }
                .accessibilityIdentifier("sample.ask")
            }
            Section("Language") {
                Button(arabic ? "English" : "العربية") {
                    arabic.toggle()
                    MedGANSupport.setLanguage(arabic ? .ar : .en)
                }
                .accessibilityIdentifier("sample.language")
            }
            // Signing in with a customer token from your backend (a short-lived JWT) hands an
            // anonymous conversation over. A real app gets the token from its own backend.
            Section("Customer") {
                if signedIn {
                    Text("Signed in").accessibilityIdentifier("sample.signedIn")
                    Button("Sign out") {
                        MedGANSupport.logout()
                        signedIn = false
                        token = ""
                    }
                    .accessibilityIdentifier("sample.logout")
                } else {
                    Button("Sign in with a token") { signingIn = true }
                        .accessibilityIdentifier("sample.signin")
                }
            }
            Section("Events") {
                Text("Last event: \(lastEvent)").accessibilityIdentifier("sample.event")
                Text("Replies: \(replies)").accessibilityIdentifier("sample.replies")
            }
        }
    }

    private var signIn: some View {
        NavigationView {
            Form {
                TextField("Customer token (JWT)", text: $token)
                    .autocapitalization(.none)
                    .disableAutocorrection(true)
                    .accessibilityIdentifier("sample.token")
                Button("Use") {
                    let value = token.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !value.isEmpty else { return }
                    MedGANSupport.identify(token: value)
                    signedIn = true
                    signingIn = false
                }
                .accessibilityIdentifier("sample.identify")
            }
            .navigationTitle("Sign in")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { signingIn = false }
                }
            }
        }
    }

    private func configure() {
        guard !ready else { return }
        let widgetBase = SampleSettings.widgetBase
        let appKey = SampleSettings.appKey
        guard !widgetBase.isEmpty, !appKey.isEmpty else {
            problem = "Set SUPPORT_WIDGET_BASE and SUPPORT_APP_KEY in Samples/iOS/Config/Local.xcconfig, or pass them to xcodebuild as build settings, then build again."
            return
        }
        do {
            try MedGANSupport.configure(widgetBase: widgetBase, appKey: appKey, language: .en)
            MedGANSupport.onEvent = { event in
                switch event {
                case .ready: lastEvent = "ready"
                case let .unavailable(code): lastEvent = "unavailable \(code)"
                case .close: lastEvent = "close"
                case .message:
                    lastEvent = "message"
                    replies += 1
                case .escalated: lastEvent = "escalated"
                case .identified: lastEvent = "identified"
                }
            }
            ready = true
        } catch {
            problem = "The sample's configuration was refused: \(error.localizedDescription)"
        }
    }
}
