import SwiftUI

struct SettingsView: View {
    @Environment(Store.self) private var store
    @State private var newCat = ""
    @State private var removing: String?
    @State private var password = ""
    @State private var changing = false
    @State private var leaving = false

    var body: some View {
        let s = store.stats, set = s.settings
        NavigationStack {
            Page {
                TitleBlock(title: "Settings", lead: "Shared by both of you.")
                Panel(title: "The basics") {
                    ForEach([s.me, s.me.other], id: \.self) { p in
                        Labelled(p == s.me ? "Your name" : "Your partner's name") {
                            CommitField(label: p == s.me ? "Your name" : "Your partner's name", value: set.name(p)) { t in
                                let n = String(t.trimmingCharacters(in: .whitespaces).prefix(24))
                                if !n.isEmpty, n != set.name(p) { store.change(.name(p, n), done: "Name saved") }
                            }
                        }
                    }
                    Labelled("Monthly household income (optional, shows what's left to save)") {
                        CommitField(label: "Monthly household income", placeholder: "Not set", value: Fmt.editable(set.income), number: true) { t in
                            let n = Fmt.parseAmount(t) ?? 0
                            if n != set.income { store.change(.income(n), done: "Income saved") }
                        }
                    }
                    Labelled("Currency") {
                        Choice(label: "Currency", value: Binding(get: { set.currency }, set: { if $0 != set.currency { store.change(.currency($0)) } }),
                               options: ((Settings.currencies.contains(set.currency) ? [] : [set.currency]) + Settings.currencies).map { ($0, $0) })
                    }
                }
                Panel(title: "Categories") {
                    Text("All show as buttons, in this order.").font(.fig(14)).foregroundStyle(Theme.mute)
                    ForEach(set.cats, id: \.self) { c in
                        HStack(spacing: 8) {
                            CategoryIcon(cat: c, size: 42)
                            Text(c)
                            Spacer(minLength: 4)
                            Button("Up") { store.change(.moveUp(c)) }.buttonStyle(QuietButton()).disabled(c == set.cats.first).accessibilityLabel("Move \(c) up")
                            Button("Remove") { removing = c }.buttonStyle(QuietButton()).disabled(set.cats.count < 2).accessibilityLabel("Remove \(c)")
                        }
                        .lineLimit(2)
                    }
                    HStack {
                        TextField("New category", text: $newCat, prompt: Text("New category").foregroundStyle(Theme.mute)).submitLabel(.done).onSubmit(addCategory)
                            .box().accessibilityIdentifier("newCategory")
                        Button("Add", action: addCategory).buttonStyle(QuietButton()).accessibilityIdentifier("addCategory")
                    }
                }
                .confirmationDialog("Remove \(removing ?? "")?", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }), titleVisibility: .visible, presenting: removing) { c in
                    Button("Remove", role: .destructive) { store.change(.removeCategory(c), done: "Removed \(c)") }
                } message: { _ in Text("Past expenses keep it. Its budgets are removed for both of you.") }
                Panel(title: "Your login") {
                    Text("Signed in as \(store.email)").font(.fig(14)).foregroundStyle(Theme.mute)
                    HStack {
                        SecureField("New password", text: $password, prompt: Text("New password").foregroundStyle(Theme.mute)).textContentType(.newPassword).box()
                        Button("Change", action: changePassword).buttonStyle(QuietButton()).disabled(changing || password.isEmpty)
                    }
                    Button("Sign out on this phone") { leaving = true }.buttonStyle(QuietButton()).accessibilityIdentifier("signOut")
                        .confirmationDialog("Sign out on this phone?", isPresented: $leaving, titleVisibility: .visible) {
                            Button("Sign out", role: .destructive) { Task { store.tab = .add; await store.engine.signOut() } }
                        } message: {
                            Text(store.waiting > 0 ? "\(store.waiting) change\(store.waiting == 1 ? " hasn't" : "s haven't") been sent yet and will be lost. Connect to the internet first to keep them."
                                : "Your expenses stay safe online.")
                        }
                }
                Text("Saved online and shared between the two of you.").font(.fig(14)).foregroundStyle(Theme.mute)
            }
            .toolbar { DoneBar() }.toolbar(.hidden, for: .navigationBar)
        }
    }

    private func addCategory() {
        let c = String(newCat.trimmingCharacters(in: .whitespaces).prefix(30))
        guard !c.isEmpty else { return }
        if store.stats.settings.cats.contains(where: { $0.caseInsensitiveCompare(c) == .orderedSame }) { return store.show("\(c) is already there") }
        newCat = ""
        store.change(.addCategory(c), done: "Added \(c)")
    }

    private func changePassword() {
        guard password.count >= 8 else { return store.show("Use at least 8 characters") }
        changing = true
        Task {
            do { try await store.engine.changePassword(password); password = ""; store.show("Password changed") }
            catch APIError.rejected(let m) { store.show("Could not change it: \(m)") }
            catch { store.show("Could not change it. Check your connection.") }
            changing = false
        }
    }
}
