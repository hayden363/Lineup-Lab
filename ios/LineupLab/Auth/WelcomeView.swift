import AuthenticationServices
import SwiftUI

/// The signed-out front door: the web game's title screen (static/play-title.js), with PLAY on top and sign-in one
/// tap away. The art is that canvas itself, rendered to TitleArt / TitleArtShort with one change: the ball on the tee
/// is smaller (half-length 50, the web's is 66), so the slogan and subtitle sit above it instead of across it.
struct WelcomeView: View {
    var onPlayAsGuest: () -> Void
    @Binding var signingIn: Bool
    @EnvironmentObject private var auth: AuthManager
    @State private var emailMode: EmailSheet.Mode?

    private static let mint = Color(red: 0.486, green: 0.949, blue: 0.651)        // #7cf2a6
    private static let ink = Color(red: 0.008, green: 0.024, blue: 0.027)         // #020607
    private static let turf = Color(red: 0.071, green: 0.259, blue: 0.184)        // #12422f

    var body: some View {
        GeometryReader { safe in
            let insets = safe.safeAreaInsets
            let width = safe.size.width + insets.leading + insets.trailing
            let height = safe.size.height + insets.top + insets.bottom
            // Positions are in the art's own pixels (196 wide), the same numbers play-title.js lays out with.
            let tall = height / width >= 1.95
            let rows: CGFloat = tall ? 425 : 349
            let scale = max(width / 196, height / rows)
            ZStack(alignment: .top) {
                Image(tall ? "TitleArt" : "TitleArtShort")
                    .resizable().interpolation(.none)
                    .frame(width: 196 * scale, height: rows * scale)
                    .frame(width: width, height: height, alignment: .top)
                    .clipped()
                    .accessibilityLabel("Lineup Lab")

                Text("The Daily Drive · \(Self.driveLabel(Date()))")
                    .font(.system(size: 16, weight: .bold).width(.condensed))
                    .foregroundStyle(Color(red: 0.79, green: 1, blue: 0.87))
                    .shadow(color: Self.ink, radius: 4)
                    .padding(.top, insets.top + 6)

                VStack(spacing: 3) {
                    Text("Set the lineup that wins.")
                        .font(.system(size: 26, weight: .black).width(.condensed).italic())
                        .foregroundStyle(.white)
                    Text("Daily NFL trivia.\nThe rarer your answer, the bigger the play.")
                        .font(.system(size: 16, weight: .bold).width(.condensed))
                        .foregroundStyle(Self.mint)
                }
                .multilineTextAlignment(.center)
                .shadow(color: Self.ink, radius: 1, y: 2)
                .shadow(color: Self.ink, radius: 8)
                .padding(.horizontal, 14)
                .padding(.top, (tall ? 176 : 80) * scale)

                playButton(width: min(148 * scale, width - 60))
                    .padding(.top, min((rows - 92) * scale, height - insets.bottom - 150))

                VStack {
                    Spacer()
                    pill("Sign in or create an account") { signingIn = true }
                        .padding(.bottom, insets.bottom + 14)
                }
                .frame(height: height)

                if signingIn { signInPanel(bottom: insets.bottom) .frame(width: width, height: height) }
                if auth.busy { ProgressView().controlSize(.large).tint(.white).frame(width: width, height: height) }
            }
            .frame(width: width, height: height, alignment: .top)
            .offset(x: -insets.leading, y: -insets.top)
        }
        .background(Color("LaunchBackground").ignoresSafeArea())
        .sheet(item: $emailMode) { mode in EmailSheet(mode: mode) }
    }

    private func playButton(width: CGFloat) -> some View {
        Button(action: onPlayAsGuest) {
            Label("PLAY", systemImage: "play.fill")
                .font(.system(size: 40, weight: .black).width(.condensed))
                .foregroundStyle(Self.ink)
                .frame(width: width, height: 76)
                .background(RoundedRectangle(cornerRadius: 10).fill(Self.mint))
                .background(RoundedRectangle(cornerRadius: 10).fill(Self.turf).offset(y: 9))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(Self.ink, lineWidth: 4))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Play today's drive")
    }

    private func pill(_ text: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(text)
                .font(.system(size: 18, weight: .bold).width(.condensed))
                .foregroundStyle(.white)
                .padding(.horizontal, 18)
                .frame(minHeight: 44)
                .background(Capsule().fill(Self.ink.opacity(0.7)))
        }
        .buttonStyle(.plain)
    }

    /// Sign-in choices over the title screen (an overlay, not a sheet, so the app's error alert can still show).
    private func signInPanel(bottom: CGFloat) -> some View {
        ZStack(alignment: .bottom) {
            Color.black.opacity(0.6)
                .contentShape(Rectangle())
                .onTapGesture { signingIn = false }
                .accessibilityHidden(true)
            VStack(spacing: 12) {
                HStack {
                    Text("Sign in").font(.title2.bold())
                    Spacer()
                    Button("Close") { signingIn = false }.frame(minHeight: 44)
                }
                Text("For your fantasy tools: Start/Sit, waivers, trades and live scores for your Sleeper or ESPN league.")
                    .font(.footnote).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                SignInWithAppleButton(.signIn, onRequest: auth.appleRequest, onCompletion: auth.appleCompletion)
                    .signInWithAppleButtonStyle(.white)
                    .frame(height: 50)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                Button {
                    Task { await auth.signInWithGoogle() }
                } label: {
                    Label("Continue with Google", systemImage: "g.circle.fill")
                        .font(.headline).frame(maxWidth: .infinity, minHeight: 50)
                }
                .buttonStyle(.bordered).tint(.white)
                HStack {
                    Button("Sign in with email") { emailMode = .login }
                    Text("·").foregroundStyle(.secondary)
                    Button("Create an account") { emailMode = .signup }
                }
                .font(.subheadline)
                HStack(spacing: 14) {
                    Link("Privacy", destination: Config.url("/legal/privacy"))
                    Link("Terms", destination: Config.url("/legal/terms"))
                    Link("Support", destination: Config.url("/support"))
                }
                .font(.caption).foregroundStyle(.secondary)
            }
            .disabled(auth.busy)
            .padding(.horizontal, 20)
            .padding(.top, 12)
            .padding(.bottom, bottom + 14)
            .frame(maxWidth: 520)
            .background(
                UnevenRoundedRectangle(topLeadingRadius: 22, topTrailingRadius: 22, style: .continuous)
                    .fill(Color("LaunchBackground"))
            )
            .accessibilityAddTraits(.isModal)
        }
    }

    /// "Drive #30 · Dec 15": the same count the web shows (Nov 16, 2026 was drive #1; the day turns over in New York).
    static func driveLabel(_ now: Date) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York") ?? .current
        let first = calendar.date(from: DateComponents(year: 2026, month: 11, day: 16)) ?? now
        let number = (calendar.dateComponents([.day], from: first, to: calendar.startOfDay(for: now)).day ?? 0) + 1
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.timeZone = calendar.timeZone
        format.dateFormat = "MMM d"
        return "Drive #\(number) · \(format.string(from: now))"
    }
}

/// The site's own email sign-in / sign-up form in a sheet. It signs in with a fetch, not a page load, so the sheet
/// watches the shared cookie store and closes as soon as the session cookie appears.
struct EmailSheet: View {
    enum Mode: String, Identifiable { case login, signup; var id: String { rawValue } }
    let mode: Mode
    @EnvironmentObject private var auth: AuthManager
    @Environment(\.dismiss) private var dismiss
    @State private var state: WebLoadState = .loading

    var body: some View {
        NavigationStack {
            WebView(url: Config.url("/?auth=\(mode.rawValue)"), state: $state)
                .ignoresSafeArea(edges: .bottom)
                .navigationTitle(mode == .login ? "Sign in" : "Create account")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 800_000_000)
                if await WebSession.shared.isSignedIn {
                    await auth.emailSignInFinished()
                    dismiss()
                    return
                }
            }
        }
    }
}
