import SwiftUI

struct SignInView: View {
    @Environment(Store.self) private var store
    @State private var email = ""
    @State private var password = ""
    @State private var error: String?
    @State private var busy = false
    @FocusState private var focus: Field?
    private enum Field { case email, password }

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                Logo().frame(height: 104).padding(.top, 48)
                Text("Our expenses").font(.fig(32, .light, relativeTo: .largeTitle))
                Text("Use the same email and password as on the website.").multilineTextAlignment(.center).foregroundStyle(Theme.mute)
                Panel {
                    Labelled("Email") {
                        TextField("", text: $email).textContentType(.username).keyboardType(.emailAddress).textInputAutocapitalization(.never)
                            .autocorrectionDisabled().focused($focus, equals: .email).submitLabel(.next).onSubmit { focus = .password }
                            .box().accessibilityLabel("Email").accessibilityIdentifier("email")
                    }
                    Labelled("Password") {
                        SecureField("", text: $password).textContentType(.password).focused($focus, equals: .password).submitLabel(.go)
                            .onSubmit(signIn).box().accessibilityLabel("Password").accessibilityIdentifier("password")
                    }
                    if let message = error ?? store.notice { Text(message).font(.fig(14)).foregroundStyle(Theme.over).accessibilityIdentifier("signInError") }
                    if store.waiting > 0 {
                        Text("\(store.stats.count(store.waiting)) not sent yet will go out after you sign in.").font(.fig(14)).foregroundStyle(Theme.mute)
                    }
                    Button(busy ? "Signing in…" : "Sign in", action: signIn).buttonStyle(MainButton())
                        .disabled(busy || email.isEmpty || password.isEmpty).accessibilityIdentifier("signIn")
                }
                .padding(.top, 8)
            }
            .padding(20).frame(maxWidth: 420).frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
    }

    private func signIn() {
        guard !busy, !email.isEmpty, !password.isEmpty else { return }
        busy = true
        error = nil
        focus = nil
        Task {
            do { try await store.engine.signIn(email: email.trimmingCharacters(in: .whitespaces), password: password) }
            catch APIError.rejected(let m) { error = m }
            catch { self.error = "Could not sign in. Please try again." }
            busy = false
        }
    }
}
