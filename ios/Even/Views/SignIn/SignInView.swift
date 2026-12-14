import AuthenticationServices
import SwiftUI

struct SignInView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.colorScheme) private var colorScheme
    @State private var error: String?
    @State private var working = false
    #if DEBUG
    @State private var showDevSignIn = false
    @State private var devName = ProcessInfo.processInfo.environment["EVEN_DEV_NAME"] ?? "Tester"
    #endif

    var body: some View {
        ZStack {
            Theme.background
                .ignoresSafeArea()

            ScrollView {
                VStack(spacing: 0) {
                    EvenMark(size: 108)
                        .padding(.bottom, 28)
                    Text("Even")
                        .font(.system(size: 44, weight: .bold))
                    Text("Split bills and keep your books — with family, friends and your AI agent.")
                        .font(.title3)
                        .multilineTextAlignment(.center)
                        .foregroundStyle(Theme.secondaryText)
                        .padding(.top, 10)
                        .padding(.horizontal, 32)

                    VStack(alignment: .leading, spacing: 18) {
                        FeatureRow(symbol: "person.3.fill", color: Theme.accent,
                                   title: "Split with your people",
                                   detail: "Trips, dinners and rent, in any currency.")
                        FeatureRow(symbol: "book.closed.fill", color: Theme.highlight,
                                   title: "Keep your own books",
                                   detail: "A private ledger for everything you spend.")
                        FeatureRow(symbol: "sparkles", color: Theme.agent,
                                   title: "Bring your agent",
                                   detail: "Claude and other agents can add and settle expenses for you.")
                    }
                    .padding(.top, 40)
                    .padding(.horizontal, 36)
                }
                .frame(maxWidth: .infinity)
                .padding(.top, 72)
                .padding(.bottom, 24)
            }
            .scrollBounceBehavior(.basedOnSize)
            .safeAreaInset(edge: .bottom) {
                VStack(spacing: 0) {
                    SignInWithAppleButton(.continue) { request in
                        request.requestedScopes = [.fullName, .email]
                    } onCompletion: { result in
                        switch result {
                        case .success(let authorization):
                            working = true
                            Task {
                                defer { working = false }
                                do { try await model.signInWithApple(authorization) } catch {
                                    self.error = error.localizedDescription
                                }
                            }
                        case .failure(let failure):
                            if (failure as? ASAuthorizationError)?.code != .canceled {
                                error = failure.localizedDescription
                            }
                        }
                    }
                    .signInWithAppleButtonStyle(.white)
                    .frame(height: 54)
                    .clipShape(.capsule)
                    .padding(.horizontal, 28)
                    .disabled(working)
                    .overlay { if working { ProgressView() } }

                    #if DEBUG
                    Button("Dev sign-in") { showDevSignIn = true }
                        .font(.footnote)
                        .padding(.top, 14)
                    Text(AppConfig.apiBase.absoluteString)
                        .font(.caption2.monospaced())
                        .foregroundStyle(Theme.secondaryText)
                        .padding(.top, 4)
                    #endif

                    Text("Even is shared with friends and family through TestFlight.")
                        .font(.footnote)
                        .foregroundStyle(Theme.secondaryText)
                        .multilineTextAlignment(.center)
                        .padding(.top, 16)
                        .padding(.horizontal, 32)
                        .padding(.bottom, 12)
                }
                .padding(.top, 12)
            }
        }
        .foregroundStyle(Theme.text)
        .ignoresSafeArea(.keyboard)
        .errorAlert($error)
        #if DEBUG
        .alert("Dev sign-in", isPresented: $showDevSignIn) {
            TextField("Name", text: $devName)
            Button("Sign In") {
                Task {
                    do { try await model.devSignIn(name: devName) } catch {
                        self.error = error.localizedDescription
                    }
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Only works against a server with DEV_LOGIN=1.")
        }
        #endif
    }
}

private struct FeatureRow: View {
    var symbol: String
    var color: Color
    var title: LocalizedStringKey
    var detail: LocalizedStringKey

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: symbol)
                .font(.title3.weight(.semibold))
                .foregroundStyle(color)
                .frame(width: 32)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                Text(detail)
                    .font(.subheadline)
                    .foregroundStyle(Theme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// The app mark: two balanced bars, white over amber, as on the icon.
struct EvenMark: View {
    var size: CGFloat

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.27, style: .continuous)
                .fill(LinearGradient(
                    colors: [Color(hex: 0x2C2C30), Color(hex: 0x161618)],
                    startPoint: .topLeading, endPoint: .bottomTrailing))
            VStack(spacing: size * 0.12) {
                Capsule().fill(Theme.text).frame(width: size * 0.52, height: size * 0.125)
                Capsule().fill(Theme.accent).frame(width: size * 0.52, height: size * 0.125)
            }
            .shadow(color: .black.opacity(0.2), radius: size * 0.04, y: size * 0.02)
        }
        .frame(width: size, height: size)
        .shadow(color: .black.opacity(0.5), radius: size * 0.15, y: size * 0.06)
        .accessibilityHidden(true)
    }
}
