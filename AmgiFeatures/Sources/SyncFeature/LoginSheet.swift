//
//  LoginSheet.swift
//  SyncFeature
//
//  Created by Vladimir Gusev on 27.03.2026.
//

package import SwiftUI
import Theme
import AnkiClients
import AnkiSync

/// The sync sign-in form. Shared with Settings → Sync Server.
package struct LoginSheet: View {
    @Environment(\.palette) private var palette

    @Binding var isPresented: Bool
    let onSuccess: () -> Void

    package init(isPresented: Binding<Bool>, onSuccess: @escaping () -> Void) {
        _isPresented = isPresented
        self.onSuccess = onSuccess
    }

    @State private var username = ""
    @State private var password = ""
    @State private var isLoading = false
    @State private var errorMessage: String?
    @FocusState private var focus: Field?

    private enum Field: Hashable { case username, password }

    package var body: some View {
        NavigationStack {
            Form {
                // Labels hidden, prompts shown, bordered, and the first field
                // focused on open: in the Mac app's form layout a titled field
                // turns into a label beside a borderless blank, with nothing
                // showing where to click — the server URL field already
                // worked this way.
                Section {
                    TextField("Username", text: $username, prompt: Text("AnkiWeb email or username"))
                        .labelsHidden()
                        .textFieldStyle(.roundedBorder)
                        .textContentType(.username)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .focused($focus, equals: .username)
                        .onSubmit { focus = .password }
                    SecureField("Password", text: $password, prompt: Text("Password"))
                        .labelsHidden()
                        .textFieldStyle(.roundedBorder)
                        .textContentType(.password)
                        .focused($focus, equals: .password)
                        .onSubmit { Task { await login() } }
                } header: {
                    Text("AnkiWeb account")
                }
                if let errorMessage {
                    Section {
                        Text(errorMessage)
                            .foregroundStyle(palette.danger)
                            .amgiFont(.caption)
                    }
                }
                Section {
                    Button {
                        Task { await login() }
                    } label: {
                        if isLoading {
                            ProgressView().frame(maxWidth: .infinity)
                        } else {
                            Text("Sign In").frame(maxWidth: .infinity)
                        }
                    }
                    .disabled(username.isEmpty || password.isEmpty || isLoading)
                }
            }
            .onAppear { focus = .username }
            .navigationTitle("Login")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { isPresented = false }
                }
            }
        }
    }

}

private extension LoginSheet {
    func login() async {
        guard !username.isEmpty, !password.isEmpty, !isLoading else { return }
        isLoading = true
        errorMessage = nil
        do {
            _ = try await SyncClient.login(username: username, password: password)
            isPresented = false
            onSuccess()
        } catch {
            errorMessage = "Login failed. Check your username and password."
        }
        isLoading = false
    }
}

#if DEBUG

// MARK: - Preview

#Preview {
    LoginSheet(isPresented: .constant(true), onSuccess: {})
}
#endif
