import SwiftUI

/// Notifications on this phone, opened from Settings: turning them on, which kinds to get, whose
/// phone it is when Home Assistant cannot tell, and a test.
struct NotificationSettingsView: View {
    @Environment(HomeStore.self) private var store
    @Environment(PushService.self) private var push
    @Environment(\.openURL) private var openURL
    @State private var isTesting = false

    private var device: String { UIDevice.spokenName }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                switch push.authorization {
                case .notDetermined:
                    footnote("Get a notification when the alarm goes off, someone rings the doorbell, the front door is left unlocked, or the pets need something.")
                    Button("Turn On Notifications") { Task { await push.enable() } }
                        .buttonStyle(PrimaryButtonStyle())
                case .denied:
                    InfoRow(systemImage: "bell.slash", title: "Notifications are off",
                            subtitle: "Allow them for Sherwani Manor in the Settings app.", minHeight: 64)
                        .card()
                    Button("Open Settings") {
                        if let url = URL(string: UIApplication.openNotificationSettingsURLString) { openURL(url) }
                    }
                    .buttonStyle(OutlineButtonStyle())
                default:
                    allowed
                }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 28)
            .readableWidth()
        }
        .screenBackground()
        .navigationTitle("Notifications")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .tabBar)
        // Allowing or refusing in the Settings app shows here on coming back.
        .task { await push.refresh() }
    }

    @ViewBuilder private var allowed: some View {
        ValueRow(key: "This \(device)", value: status, valueColor: statusColor)
            .card()
        if case .failed(let message) = push.registration, !store.isDemo {
            footnote(message)
        }
        if push.registration == .needsOwner || push.owner != nil {
            ownerChoice
        }

        SectionHeading(title: "Tell Me About", small: true)
        CardRows {
            ForEach(PushKind.allCases) { kind in
                Toggle(isOn: Binding(get: { push.muted.isOn(kind) }, set: { push.setOn(kind, $0) })) {
                    HStack(spacing: 12) {
                        IconBadge(systemImage: kind.systemImage)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(kind.title).font(Typeface.title).foregroundStyle(Palette.text)
                            Text(kind.detail).font(Typeface.detail).foregroundStyle(Palette.secondary)
                        }
                    }
                }
                .toggleStyle(OutlineToggleStyle())
                .frame(minHeight: 64)
            }
        }
        footnote("These choices are for this \(device) only. A notification's buttons open the app. Unlock asks for \(Biometry.current.name ?? "the passcode") first, and Turn Off asks for \(Biometry.current.name.map { "\($0) or " } ?? "")the alarm's code.")

        if store.isDemo {
            demo
        } else {
            test
        }
    }

    // MARK: - Whose phone

    /// Shown when Home Assistant cannot tell whose phone this is from the signed-in user.
    @ViewBuilder private var ownerChoice: some View {
        SectionHeading(title: "This \(device) Belongs To", small: true)
        CardRows {
            ForEach(HouseConfig.people) { person in
                Button { push.setOwner(person.key) } label: {
                    InfoRow(title: person.name) {
                        if owner == person.key {
                            Image(systemName: "checkmark").font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(Palette.text)
                        }
                    }
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(owner == person.key ? .isSelected : [])
            }
        }
        footnote("Home Assistant sends each person's notifications to their own devices.")
    }

    /// The person this phone is registered to, or the one chosen here while that is still being sent.
    private var owner: String? {
        if case .registered(let person) = push.registration { return person }
        return push.owner
    }

    // MARK: - Status

    private var status: String {
        switch push.registration {
        case .registered(let person):
            let name = HouseConfig.people.first { $0.key == person }?.name ?? person
            return store.isDemo ? "On for \(name) (demo)" : "On for \(name)"
        case .waiting: return store.canSendCommands ? "Setting up…" : "Waiting for Home Assistant"
        case .needsOwner: return "Choose whose it is"
        case .failed: return "Not set up"
        }
    }

    private var statusColor: Color {
        switch push.registration {
        case .registered, .waiting: Palette.text
        case .needsOwner, .failed: Palette.warning
        }
    }

    // MARK: - Trying it out

    @ViewBuilder private var test: some View {
        Button {
            isTesting = true
            Task {
                await push.sendTest()
                isTesting = false
            }
        } label: {
            Text(isTesting ? "Sending…" : "Send Test Notification")
        }
        .buttonStyle(OutlineButtonStyle())
        .disabled(isTesting || !isRegistered || !store.canSendCommands)
        .padding(.top, 6)
        if let result = push.testResult {
            footnote(result)
        }
    }

    private var isRegistered: Bool {
        if case .registered = push.registration { return true }
        return false
    }

    /// Demo mode: made-up notifications posted from the phone itself.
    @ViewBuilder private var demo: some View {
        SectionHeading(title: "Try One", small: true)
        CardRows {
            ForEach(PushKind.allCases) { kind in
                Button { push.postDemo(kind) } label: {
                    InfoRow(title: kind.demo.title, subtitle: kind.demo.message, minHeight: 60) {
                        Text("Send").font(Typeface.detail).foregroundStyle(Palette.secondary)
                    }
                }
                .buttonStyle(.plain)
                .disabled(!push.muted.isOn(kind))
                .opacity(push.muted.isOn(kind) ? 1 : 0.4)
            }
        }
        footnote("Each arrives three seconds later, made on this \(device). Nothing is sent to or from the house.")
    }
}
