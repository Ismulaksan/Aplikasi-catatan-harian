import SwiftUI
import DayNoteCore

/// Protected Route Gate for DAYNOTE AI (Supabase Auth + explicit Offline Local-Only opt-in).
/// Protects cloud-synced features until a valid Supabase session is verified via Keychain,
/// while preserving DAYNOTE AI's offline-first principle (spec §27).
public struct AuthGateView: View {
    @EnvironmentObject private var app: AppContainer
    @EnvironmentObject private var auth: SupabaseAuthService
    @EnvironmentObject private var store: DayNoteStore
    @Environment(\.colorScheme) private var scheme

    @State private var mode: AuthMode = .signIn
    @State private var email: String = ""
    @State private var password: String = ""
    @State private var displayName: String = ""
    @State private var showSupabaseConfig: Bool = false
    @State private var supabaseURL: String = ""
    @State private var publishableKey: String = ""
    @State private var feedbackMessage: String?
    @State private var isError: Bool = false

    enum AuthMode: String, CaseIterable { case signIn = "Sign In", signUp = "Create Account" }

    public init() {}

    public var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    AIOrbView(state: auth.isBusy ? .thinking : .idle, size: 92)

                    VStack(spacing: 6) {
                        Text("DAYNOTE AI")
                            .font(DayNoteTypography.displayTitle)
                            .foregroundStyle(DayNoteTheme.primary(scheme))
                        Text("Sign in with Supabase Auth to protect your cloud memory, tasks, and AI sync.")
                            .font(DayNoteTypography.caption)
                            .foregroundStyle(DayNoteTheme.secondaryText(scheme))
                            .multilineTextAlignment(.center)
                    }
                    .padding(.horizontal)

                    DayNoteCard {
                        VStack(spacing: 14) {
                            Picker("Auth Mode", selection: $mode) {
                                ForEach(AuthMode.allCases, id: \.self) { m in Text(m.rawValue).tag(m) }
                            }
                            .pickerStyle(.segmented)

                            if mode == .signUp {
                                TextField("Full Name", text: $displayName)
                                    .textFieldStyle(.roundedBorder)
                            }

                            TextField("Email address", text: $email)
                                .textFieldStyle(.roundedBorder)
                                #if os(iOS)
                                .keyboardType(.emailAddress)
                                .textInputAutocapitalization(.never)
                                #endif

                            SecureField("Password (min 8 characters)", text: $password)
                                .textFieldStyle(.roundedBorder)

                            DisclosureGroup("Supabase Project Connection", isExpanded: $showSupabaseConfig) {
                                VStack(alignment: .leading, spacing: 8) {
                                    TextField("https://<project-ref>.supabase.co", text: $supabaseURL)
                                        .textFieldStyle(.roundedBorder)
                                        #if os(iOS)
                                        .keyboardType(.URL)
                                        .textInputAutocapitalization(.never)
                                        #endif
                                    TextField("sb_publishable_...", text: $publishableKey)
                                        .textFieldStyle(.roundedBorder)
                                        #if os(iOS)
                                        .textInputAutocapitalization(.never)
                                        #endif
                                    Text("Use your Supabase Publishable Key only — never paste a Secret / service_role key into iOS.")
                                        .font(.caption2)
                                        .foregroundStyle(DayNoteTheme.secondaryText(scheme))
                                }
                                .padding(.top, 6)
                            }
                            .font(DayNoteTypography.caption)

                            if let feedbackMessage {
                                Text(feedbackMessage)
                                    .font(DayNoteTypography.caption)
                                    .foregroundStyle(isError ? DayNoteTheme.urgentColor : DayNoteTheme.lowColor)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }

                            Button {
                                Task { await submit() }
                            } label: {
                                HStack {
                                    if auth.isBusy { ProgressView().tint(.white) }
                                    Text(mode == .signIn ? "Sign In with Supabase" : "Create Protected Account")
                                        .font(DayNoteTypography.cardTitle)
                                }
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 10)
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(DayNoteTheme.primary(scheme))
                            .disabled(auth.isBusy || email.trimmed.isEmpty || password.count < 8)
                        }
                    }

                    // Offline-First Local-Only opt-in (keeps cloud routes locked)
                    DayNoteCard(padding: 14) {
                        VStack(spacing: 8) {
                            Text("Prefer On-Device Only?")
                                .font(DayNoteTypography.cardTitle)
                            Text("Use DAYNOTE AI completely offline with local SwiftData storage. Cloud sync and backend AI routes remain locked until you sign in.")
                                .font(.caption2)
                                .foregroundStyle(DayNoteTheme.secondaryText(scheme))
                                .multilineTextAlignment(.center)
                            Button("Continue Offline (Local-Only Mode)") {
                                store.fetchPreferences().routingMode = .localOnly
                                store.save()
                                auth.continueOfflineLocalOnly()
                            }
                            .buttonStyle(.bordered)
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
                .padding()
            }
            .background(DayNoteTheme.background(scheme).ignoresSafeArea())
            .onAppear {
                supabaseURL = auth.supabaseURLString
                publishableKey = auth.publishableKey
                if !auth.isSupabaseConfigured { showSupabaseConfig = true }
            }
        }
    }

    private func submit() async {
        auth.supabaseURLString = supabaseURL
        auth.publishableKey = publishableKey
        feedbackMessage = nil
        isError = false

        do {
            if mode == .signUp {
                try await auth.signUp(email: email, password: password, displayName: displayName)
            } else {
                try await auth.signIn(email: email, password: password)
            }
            if case let .authenticated(user) = auth.sessionState {
                store.currentUser.email = user.email
                store.currentUser.isLocalGuest = false
                if !displayName.trimmed.isEmpty { store.currentUser.displayName = displayName.trimmed }
                store.save()
            }
        } catch let err as SupabaseAuthError {
            isError = (err.errorDescription != SupabaseAuthError.emailConfirmationRequired.errorDescription)
            feedbackMessage = err.errorDescription
        } catch {
            isError = true
            feedbackMessage = error.localizedDescription
        }
    }
}
