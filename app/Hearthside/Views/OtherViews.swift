import SwiftUI

struct PeopleView: View {
    @Environment(HomeStore.self) private var store

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                SectionHeading(title: "Household", note: "\(store.peopleHome) of \(HouseConfig.people.count) home")
                    .padding(.top, -10)
                CardRows {
                    ForEach(HouseConfig.people) { person in
                        if let floorId = store.placement(of: person)?.floorId {
                            NavigationLink { HouseView(focus: HouseFocus(floorId: floorId)) } label: {
                                PersonRow(person: person, tall: true, opens: true)
                            }
                            .buttonStyle(.plain)
                            .accessibilityHint("Shows their floor of the house")
                        } else {
                            PersonRow(person: person, tall: true)
                        }
                    }
                }
                let unknown = store.unidentifiedRooms()
                let guests = store.othersHome.guests
                if !unknown.isEmpty || !guests.isEmpty {
                    SectionHeading(title: "Not identified")
                    CardRows {
                        ForEach(guests, id: \.name) { guest in
                            InfoRow(systemImage: "person.badge.key",
                                    title: guest.since.map { "\(guest.name) · home since \(shortTime($0))" } ?? "\(guest.name) · home",
                                    minHeight: 56)
                        }
                        ForEach(unknown) { room in
                            InfoRow(systemImage: "questionmark", title: "Someone in the \(room.name)", minHeight: 56)
                        }
                    }
                }
                if !store.presenceIsRunning {
                    footnote("Rooms aren't shown: Home Assistant's presence integration isn't running, so home or away comes from Bluetooth alone.")
                }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 28)
            .readableWidth()
        }
        .screenBackground()
        .navigationTitle("People")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .tabBar)
    }
}

struct SettingsView: View {
    @Environment(HomeStore.self) private var store
    @Environment(PushService.self) private var push
    @AppStorage(Preference.showPresenceSensors) private var showsSensors = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                SectionHeading(title: "Activity", small: true).padding(.top, -8)
                CardRows {
                    NavigationLink { ActivityView() } label: {
                        InfoRow(systemImage: "clock", title: "Activity", subtitle: latestActivity, minHeight: 60) { Chevron() }
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("Shows what has happened in the house")
                }

                SectionHeading(title: "Household", small: true)
                CardRows {
                    NavigationLink { PeopleView() } label: {
                        InfoRow(systemImage: "person.2", title: "People") { Chevron() }
                    }
                    .buttonStyle(.plain)
                    InfoRow(systemImage: "key", title: "Guest Codes")
                }

                SectionHeading(title: "House", small: true)
                CardRows {
                    ForEach(HouseLayout.floors) { floor in
                        ValueRow(key: floor.name, value: "\(HouseLayout.listedRooms(on: floor).count) rooms")
                    }
                }

                SectionHeading(title: "3D House", small: true)
                Toggle(isOn: $showsSensors) {
                    Text("Show Presence Sensors").font(Typeface.title).foregroundStyle(Palette.text)
                }
                .toggleStyle(OutlineToggleStyle())
                .frame(minHeight: 56)
                .card()
                footnote("Marks where each presence sensor is mounted and the way it faces.")

                SectionHeading(title: "Energy", small: true)
                CardRows {
                    NavigationLink { EnergyView() } label: {
                        InfoRow(systemImage: "bolt", title: "Usage & Cost") {
                            HStack(spacing: 8) {
                                Text("Home").font(Typeface.detail).foregroundStyle(Palette.secondary)
                                Chevron()
                            }
                        }
                    }
                    .buttonStyle(.plain)
                }

                SectionHeading(title: "Security & Alerts", small: true)
                CardRows {
                    // The way back to alerts marked as read, which Home no longer shows.
                    NavigationLink { AlertsView() } label: {
                        InfoRow(systemImage: "bell", title: "Alerts") {
                            HStack(spacing: 8) {
                                Text(store.readAlerts.summary(store.alerts)).font(Typeface.detail).foregroundStyle(Palette.secondary)
                                Chevron()
                            }
                        }
                    }
                    .buttonStyle(.plain)
                    NavigationLink { NotificationSettingsView() } label: {
                        InfoRow(systemImage: "bell.badge", title: "Notifications") {
                            HStack(spacing: 8) {
                                Text(notificationsSummary).font(Typeface.detail).foregroundStyle(Palette.secondary)
                                Chevron()
                            }
                        }
                    }
                    .buttonStyle(.plain)
                    ValueRow(key: "\(Biometry.current.name ?? "Passcode") to Unlock", value: "Always")
                    ValueRow(key: "Auto-Lock Front Door", value: "2 min")
                }

                SectionHeading(title: "Voice", small: true)
                CardRows {
                    NavigationLink { VoiceSettingsView() } label: {
                        InfoRow(systemImage: "mic", title: "Voice") {
                            HStack(spacing: 8) {
                                Text(voiceSummary).font(Typeface.detail).foregroundStyle(Palette.secondary)
                                Chevron()
                            }
                        }
                    }
                    .buttonStyle(.plain)
                }

                SectionHeading(title: "Home Assistant", small: true)
                CardRows {
                    NavigationLink { HomeAssistantSettingsView() } label: {
                        InfoRow(systemImage: "server.rack", title: "Connection") {
                            HStack(spacing: 8) {
                                Text(store.connectionSummary).font(Typeface.detail).foregroundStyle(Palette.secondary)
                                Chevron()
                            }
                        }
                    }
                    .buttonStyle(.plain)
                    Toggle(isOn: Binding(get: { store.isDemo }, set: { store.setDemoMode($0) })) {
                        HStack(spacing: 12) {
                            IconBadge(systemImage: "wand.and.stars")
                            Text("Demo Data").font(Typeface.title).foregroundStyle(Palette.text)
                        }
                    }
                    .toggleStyle(OutlineToggleStyle())
                    .frame(minHeight: 52)
                }
                footnote(store.isDemo
                         ? "Showing made-up people and devices. Nothing you do reaches the house. Turn off to connect to Home Assistant again."
                         : "Shows made-up people and devices instead of the house, for trying the app out. Your connection is kept.")
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 28)
            .readableWidth()
        }
        .screenBackground()
        .navigationTitle("Settings")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .tabBar)
        // For the latest event under Activity.
        .task(id: store.canSendCommands) { await store.loadActivity(.today) }
    }

    /// The newest thing that happened today: "Office set to 70° · 9:10 AM".
    private var latestActivity: String {
        guard let latest = store.activity.first else { return "What has happened in the house" }
        return "\(latest.title) · \(shortTime(latest.date))"
    }

    /// Whether replies are spoken, in a word.
    private var voiceSummary: String {
        let setting = VoiceSpeaking(rawValue: UserDefaults.standard.string(forKey: Preference.voiceSpeaking) ?? "") ?? .auto
        return "Spoken replies: \(setting.title)"
    }

    /// Notifications on this phone, in a word or two.
    private var notificationsSummary: String {
        switch push.authorization {
        case .notDetermined: return "Off"
        case .denied: return "Not allowed"
        default:
            if case .registered = push.registration { return "On" }
            return "Setting up"
        }
    }
}

/// A time in a few words: "5:10 PM" (or "at 5:10 PM") today, "Mon 5:10 PM" this week, else "Nov 28".
func shortTime(_ date: Date, at: Bool = false) -> String {
    let time = date.formatted(date: .omitted, time: .shortened)
    if Calendar.current.isDateInToday(date) { return at ? "at \(time)" : time }
    if date > Date().addingTimeInterval(-6 * 24 * 60 * 60) {
        return "\(date.formatted(.dateTime.weekday(.abbreviated))) \(time)"
    }
    return date.formatted(.dateTime.month(.abbreviated).day())
}

/// Grey small print under a card.
func footnote(_ text: String) -> some View {
    Text(text)
        .font(Typeface.footnote)
        .lineSpacing(2)
        .foregroundStyle(Palette.secondary)
        .frame(maxWidth: .infinity, alignment: .leading)
}

/// The addresses and access token for Home Assistant, opened from Settings.
struct HomeAssistantSettingsView: View {
    @Environment(HomeStore.self) private var store
    @State private var url = ""
    @State private var remoteURL = ""
    /// Whether a token is already in the Keychain, so the field can be left empty to keep it.
    @State private var hasSavedToken = false
    @State private var token = ""
    @State private var showsToken = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 8) {
                    Text("Status").font(Typeface.key).foregroundStyle(Palette.secondary)
                    Spacer(minLength: 8)
                    Circle().fill(statusColor).frame(width: 8, height: 8)
                    Text(store.connectionDetail).font(Typeface.value).foregroundStyle(Palette.text)
                        .multilineTextAlignment(.trailing)
                }
                .frame(minHeight: 52)
                .card()
                .accessibilityElement(children: .combine)

                VStack(alignment: .leading, spacing: 8) {
                    Text("Home address").font(Typeface.caption).foregroundStyle(Palette.secondary)
                    TextField("", text: $url, prompt: Text("http://homeassistant.local:8123").foregroundStyle(Palette.placeholder))
                        .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                        .modifier(FieldStyle())
                    footnote("Used whenever this \(UIDevice.spokenName) is on the home network.")
                }
                .padding(.top, 8)

                VStack(alignment: .leading, spacing: 8) {
                    Text("Remote address (optional)").font(Typeface.caption).foregroundStyle(Palette.secondary)
                    TextField("", text: $remoteURL, prompt: Text("https://your-home.ui.nabu.casa").foregroundStyle(Palette.placeholder))
                        .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                        .modifier(FieldStyle())
                    footnote("Used over the internet when the home address does not answer, so the app works away from home.")
                }

                VStack(alignment: .leading, spacing: 8) {
                    Text("Access token").font(Typeface.caption).foregroundStyle(Palette.secondary)
                    HStack(alignment: .top, spacing: 8) {
                        Group {
                            if showsToken {
                                // Wraps over several lines so the whole token can be read and checked.
                                TextField("", text: $token, prompt: Text(tokenPrompt).foregroundStyle(Palette.placeholder),
                                          axis: .vertical)
                                    .lineLimit(1...8)
                                    .font(.footnote.monospaced())
                                    .textContentType(.oneTimeCode)
                                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                            } else {
                                // Marked as a one-time code so iOS does not offer to save the token as a password
                                // when the field is switched to plain text or the screen closes.
                                SecureField("", text: $token, prompt: Text(tokenPrompt).foregroundStyle(Palette.placeholder))
                                    .textContentType(.oneTimeCode)
                            }
                        }
                        .modifier(FieldStyle())
                        Button {
                            showsToken.toggle()
                        } label: {
                            Image(systemName: showsToken ? "eye.slash" : "eye")
                                .font(.system(size: 17))
                                .foregroundStyle(Palette.text)
                                .frame(width: 48, height: 48)
                                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Palette.border, lineWidth: 1))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(showsToken ? "Hide access token" : "Show access token")
                    }
                    if !token.isEmpty {
                        Label(tokenLooksRight ? "Looks like a Home Assistant token (\(tokenLength) characters)"
                                              : "This is not a Home Assistant token (\(tokenLength) characters). They are about 180 characters and start with eyJ.",
                              systemImage: tokenLooksRight ? "checkmark.circle" : "exclamationmark.triangle")
                            .font(Typeface.footnote)
                            .foregroundStyle(tokenLooksRight ? Palette.good : Palette.warning)
                    }
                }

                Button("Connect") {
                    let cleanToken = token.trimmingCharacters(in: .whitespacesAndNewlines)
                    let remote = Self.address(remoteURL, defaultScheme: "https")
                    // An empty token field keeps the saved token. A remote address that cannot be read is not dropped silently.
                    if let home = Self.address(url, defaultScheme: "http"),
                       remote != nil || remoteURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                       store.connect(home: home, remote: remote, token: cleanToken.isEmpty ? nil : cleanToken) {
                        token = ""
                        showsToken = false
                        hasSavedToken = true
                    }
                }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(url.trimmingCharacters(in: .whitespaces).isEmpty
                          || (token.trimmingCharacters(in: .whitespaces).isEmpty && !hasSavedToken))
                footnote("Create a token in Home Assistant under your profile > Security > Long-lived access tokens. The token and both addresses are stored in the Keychain on this device.")

                if !store.isDemo, store.connection != .notSetUp {
                    Button("Disconnect", role: .destructive) { store.signOut() }
                        .buttonStyle(OutlineButtonStyle(tint: Palette.alarm, border: Palette.alarmBorder))
                        .padding(.top, 16)
                    footnote("Forgets the addresses and token on this \(UIDevice.spokenName).")
                }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 28)
            .readableWidth()
        }
        .screenBackground()
        .navigationTitle("Home Assistant")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .tabBar)
        .onAppear {
            if url.isEmpty { url = Keychain.load("ha_url") ?? "" }
            if remoteURL.isEmpty { remoteURL = Keychain.load("ha_remote_url") ?? "" }
            hasSavedToken = Keychain.load("ha_token") != nil
        }
    }

    private var tokenPrompt: String {
        hasSavedToken ? "Saved. Leave empty to keep it" : "Long-lived access token"
    }

    /// Reads an address as typed or pasted, which often carries stray spaces or a line break and may
    /// have no scheme. Nil when it is empty or has no host.
    static func address(_ text: String, defaultScheme: String) -> URL? {
        var address = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !address.isEmpty else { return nil }
        if !address.contains("://") { address = defaultScheme + "://" + address }
        guard let url = URL(string: address), url.host != nil else { return nil }
        return url
    }

    private var statusColor: Color {
        switch store.connection {
        case .connected: Palette.good
        case .demo: .purple
        case .connecting, .reconnecting: Palette.warning
        case .unreachable: Palette.alarm
        case .notSetUp: Palette.secondary
        }
    }

    /// Home Assistant tokens are three dot-separated parts that start with "eyJ". This only checks the shape.
    private var tokenLooksRight: Bool {
        let text = token.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.hasPrefix("eyJ") && text.count > 100 && text.split(separator: ".").count == 3
            && !text.contains(where: { $0.isWhitespace })
    }

    private var tokenLength: Int { token.trimmingCharacters(in: .whitespacesAndNewlines).count }
}

/// The designs' outlined text field.
private struct FieldStyle: ViewModifier {
    func body(content: Content) -> some View {
        content
            .font(.system(size: 15))
            .foregroundStyle(Palette.text)
            .padding(.horizontal, 14)
            .padding(.vertical, 13)
            .frame(minHeight: 48)
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Palette.border, lineWidth: 1))
    }
}

extension HomeStore {
    /// A word or two for the Settings row.
    var connectionSummary: String {
        switch connection {
        case .demo: return "Demo data"
        case .notSetUp: return "Not set up"
        case .connecting: return "Connecting…"
        case .connected: return "Connected"
        case .reconnecting: return "Reconnecting…"
        case .unreachable: return "Not connected"
        }
    }

    /// The same, with the route in use while connected, or the reason when the connection failed.
    var connectionDetail: String {
        if connection == .unreachable, case .failed(let message) = status { return "Not connected: \(message)" }
        if connection == .connected, let route { return "Connected · \(route.title)" }
        return connectionSummary
    }
}
