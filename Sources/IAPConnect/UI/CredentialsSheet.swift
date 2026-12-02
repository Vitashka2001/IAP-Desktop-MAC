import SwiftUI

/// Вікно входу перед запуском FreeRDP — замість стандартного діалогу FreeRDP.
struct CredentialsSheet: View {
    @Environment(AppState.self) private var state
    let request: CredentialsRequest

    private enum Field: Hashable { case username, password, domain }

    // Атрибут @State у SDK macOS 27 — макрос, якого немає в Command Line Tools; див. README.
    private let usernameState: State<String>
    private let passwordState = State(initialValue: "")
    private let domainState: State<String>
    private let rememberState: State<Bool>
    private let showPasswordState = State(initialValue: false)
    @FocusState private var focus: Field?

    init(request: CredentialsRequest) {
        self.request = request
        usernameState = State(initialValue: request.username)
        domainState = State(initialValue: request.domain)
        rememberState = State(initialValue: request.rememberByDefault)
    }

    private var username: String { usernameState.wrappedValue.trimmingCharacters(in: .whitespaces) }
    private var password: String { passwordState.wrappedValue }
    private var showPassword: Bool {
        get { showPasswordState.wrappedValue }
        nonmutating set { showPasswordState.wrappedValue = newValue }
    }

    private var canConnect: Bool { !username.isEmpty && !password.isEmpty }

    var body: some View {
        VStack(spacing: 18) {
            header

            if let error = request.errorMessage {
                ErrorBanner(text: error)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }

            VStack(spacing: 10) {
                CredentialField(icon: "person.fill", isFocused: focus == .username) {
                    TextField(String(localized: "Користувач"), text: usernameState.projectedValue, prompt: Text(String(localized: "Користувач, напр. Administrator")))
                        .textContentType(.username)
                        .focused($focus, equals: .username)
                        .onSubmit { focus = .password }
                }

                CredentialField(icon: "key.fill", isFocused: focus == .password) {
                    HStack(spacing: 6) {
                        Group {
                            if showPassword {
                                TextField(String(localized: "Пароль"), text: passwordState.projectedValue, prompt: Text(String(localized: "Пароль")))
                            } else {
                                SecureField(String(localized: "Пароль"), text: passwordState.projectedValue, prompt: Text(String(localized: "Пароль")))
                            }
                        }
                        .textContentType(.password)
                        .focused($focus, equals: .password)
                        .onSubmit(connect)

                        Button {
                            showPassword.toggle()
                            focus = .password
                        } label: {
                            Image(systemName: showPassword ? "eye.slash" : "eye")
                                .foregroundStyle(.secondary)
                                .frame(width: 16)
                        }
                        .buttonStyle(.plain)
                        .hoverHighlight()
                        .help(showPassword ? String(localized: "Сховати пароль") : String(localized: "Показати пароль"))
                    }
                }

                CredentialField(icon: "building.2.fill", isFocused: focus == .domain) {
                    TextField(String(localized: "Домен"), text: domainState.projectedValue, prompt: Text(String(localized: "Домен (необов'язково)")))
                        .focused($focus, equals: .domain)
                        .onSubmit(connect)
                }
            }

            VStack(alignment: .leading, spacing: 2) {
                Toggle(String(localized: "Запам'ятати пароль у Keychain"), isOn: rememberState.projectedValue)
                    .toggleStyle(.checkbox)
                Text(rememberState.wrappedValue
                    ? String(localized: "Наступного разу вхід буде автоматичним.")
                    : String(localized: "Пароль буде використано тільки для цього підключення."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.leading, 20)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            HStack(spacing: 10) {
                Label(String(localized: "Пароль не потрапляє в журнал і список процесів"), systemImage: "lock.shield")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .labelStyle(.titleAndIcon)
                    .lineLimit(2)
                Spacer(minLength: 8)
                Button(String(localized: "Скасувати"), role: .cancel) {
                    state.completeCredentials(nil)
                }
                .keyboardShortcut(.cancelAction)
                .controlSize(.large)
                .hoverLift()

                Button(action: connect) {
                    Label(String(localized: "Підключитися"), systemImage: "arrow.right.circle.fill")
                        .labelStyle(.titleAndIcon)
                }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .hoverLift()
                .disabled(!canConnect)
            }
        }
        .padding(.horizontal, 28)
        .padding(.top, 26)
        .padding(.bottom, 20)
        .frame(width: 440)
        .background(alignment: .top) {
            LinearGradient(
                colors: [Color.accentColor.opacity(0.16), Color.accentColor.opacity(0)],
                startPoint: .top,
                endPoint: .bottom
            )
            .frame(height: 170)
        }
        .onAppear {
            DispatchQueue.main.async {
                focus = request.username.isEmpty ? .username : .password
            }
        }
    }

    private var header: some View {
        VStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(LinearGradient(
                        colors: [
                            Color(red: 0.20, green: 0.55, blue: 0.98),
                            Color(red: 0.27, green: 0.25, blue: 0.80),
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ))
                    .shadow(color: Color(red: 0.25, green: 0.35, blue: 0.9).opacity(0.35), radius: 10, y: 5)
                Image(systemName: "lock.display")
                    .font(.system(size: 30, weight: .semibold))
                    .foregroundStyle(.white)
            }
            .frame(width: 64, height: 64)

            VStack(spacing: 4) {
                Text(String(localized: "Вхід на \(request.key.name)"))
                    .font(.title2.bold())
                    .multilineTextAlignment(.center)
                Text(String(localized: "Windows · \(request.key.project) · через IAP \(request.address)"))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
            }
        }
    }

    private func connect() {
        guard canConnect else {
            focus = username.isEmpty ? .username : .password
            return
        }
        state.completeCredentials(CredentialsResponse(
            username: username,
            domain: domainState.wrappedValue.trimmingCharacters(in: .whitespaces),
            password: password,
            remember: rememberState.wrappedValue
        ))
    }
}

/// Поле вводу з іконкою: заокруглена рамка, яка підсвічується у фокусі.
private struct CredentialField<Content: View>: View {
    let icon: String
    let isFocused: Bool
    @ViewBuilder let content: Content

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .foregroundStyle(isFocused ? Color.accentColor : Color.secondary)
                .frame(width: 18)
            content
                .textFieldStyle(.plain)
                .font(.body)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background {
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(Color(nsColor: .textBackgroundColor))
                .shadow(color: .black.opacity(isFocused ? 0.12 : 0.04), radius: isFocused ? 4 : 1, y: 1)
        }
        .overlay {
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(
                    isFocused ? Color.accentColor : Color(nsColor: .separatorColor),
                    lineWidth: isFocused ? 2 : 1
                )
        }
        .animation(.easeOut(duration: 0.15), value: isFocused)
    }
}

private struct ErrorBanner: View {
    let text: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.red)
            Text(text)
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(10)
        .background(Color.red.opacity(0.12), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(Color.red.opacity(0.3), lineWidth: 1)
        }
    }
}
