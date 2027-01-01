import SwiftUI

/// Shown in place of the tabs whenever the house cannot be shown live: while connecting, when Home
/// Assistant cannot be reached (over the home network or, with a remote address saved, the internet),
/// and before a connection has been set up.
struct NotConnectedView: View {
    @Environment(HomeStore.self) private var store
    @Environment(AppRouter.self) private var router

    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                switch store.connection {
                case .notSetUp: notSetUp
                case .unreachable: unreachable
                default: connecting
                }
                if store.connection != .notSetUp, store.shopping.hasList { shoppingList }
            }
            .padding(.horizontal, 20)
            .padding(.top, 56)
            .readableWidth()
            .frame(maxWidth: .infinity)
        }
        .screenBackground()
        .navigationTitle("Sherwani Manor")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                NavigationLink { SettingsView() } label: {
                    Image(systemName: "gearshape")
                }
                .accessibilityLabel("Settings")
            }
        }
        .animation(.smooth, value: store.connection)
        .animation(.smooth, value: store.isOnWiFi)
        .animation(.smooth, value: store.isOnline)
    }

    private func heading(_ title: String, _ text: String) -> some View {
        VStack(spacing: 8) {
            Text(title)
                .font(Typeface.section)
                .foregroundStyle(Palette.text)
            Text(text)
                .font(.system(size: 15))
                .lineSpacing(3)
                .foregroundStyle(Palette.secondary)
        }
        .multilineTextAlignment(.center)
    }

    // MARK: - The shopping list

    /// The shopping list is the one thing the phone keeps a copy of, so it opens from here too:
    /// in a store with no signal, this screen is what the app shows.
    private var shoppingList: some View {
        let shopping = store.shopping
        let asOf = shopping.syncedAt.map { " · \(ShoppingText.asOf($0))" } ?? ""
        return Button { router.open(.shopping) } label: {
            InfoRow(systemImage: "cart", title: shopping.isShopping ? "Back to the Shop" : "Shopping List",
                    subtitle: ShoppingList.countText(shopping.items) + asOf) { Chevron() }
                .multilineTextAlignment(.leading)
                .frame(minHeight: 60)
                .card()
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityHint("Opens the list kept on this \(UIDevice.spokenName)")
        .padding(.top, 10)
    }

    // MARK: - Connecting

    private var connecting: some View {
        VStack(spacing: 20) {
            ProgressView()
                .controlSize(.large)
                .tint(Palette.secondary)
            Text("Connecting to Home Assistant…")
                .font(Typeface.section)
                .foregroundStyle(Palette.text)
            if !store.hasRemoteAddress, !store.isOnWiFi { wifiHint }
        }
    }

    // MARK: - Cannot reach Home Assistant

    private var unreachable: some View {
        VStack(spacing: 20) {
            Image(systemName: "wifi")
                .font(.system(size: 56, weight: .light))
                .foregroundStyle(Palette.warning)
                .symbolEffect(.variableColor.iterative, options: .repeating)
                .accessibilityHidden(true)

            if store.hasRemoteAddress {
                // Wi-Fi is not needed: the remote address works from anywhere with a connection.
                heading("Can't Reach Home Assistant",
                        "Sherwani Manor tried your home network and the internet, and Home Assistant answered on neither.")
                hint(systemImage: store.isOnline ? "exclamationmark.triangle" : "antenna.radiowaves.left.and.right.slash",
                     text: store.isOnline
                        ? "This \(UIDevice.spokenName) is online, so Home Assistant or its remote access may be down. It may also be the remote address in Settings."
                        : "This \(UIDevice.spokenName) is offline. Turn on Wi-Fi or cellular data.")
                    .padding(.top, 10)
            } else {
                heading("Join Your Home Wi-Fi",
                        "Sherwani Manor connects to Home Assistant over your home network. Join the home Wi-Fi to see and control the house.")

                wifiHint.padding(.top, 10)
            }

            Button {
                store.reconnectNow()
            } label: {
                HStack(spacing: 8) {
                    if store.status == .connecting { ProgressView().tint(Palette.background) }
                    Text(store.status == .connecting ? "Trying…" : "Try Again")
                }
            }
            .buttonStyle(PrimaryButtonStyle())
            .disabled(store.status == .connecting)
            .padding(.top, 10)

            Text(store.hasRemoteAddress
                 ? "The app also connects by itself as soon as it can reach Home Assistant."
                 : "The app also connects by itself as soon as it can reach Home Assistant. To use it away from home, add a remote address in Settings.")
                .font(Typeface.footnote)
                .foregroundStyle(Palette.secondary)
                .multilineTextAlignment(.center)
        }
    }

    /// Which network the phone is on, and how to join the home one.
    private var wifiHint: some View {
        hint(systemImage: store.isOnWiFi ? "wifi" : "cellularbars",
             text: store.isOnWiFi
                ? "This \(UIDevice.spokenName) is on Wi-Fi, but can't reach Home Assistant. Check it's on the home network, not a neighbor's or a guest network."
                : "This \(UIDevice.spokenName) isn't on Wi-Fi. Open Control Center or Settings › Wi-Fi and join the home network.")
    }

    private func hint(systemImage: String, text: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: systemImage)
                .foregroundStyle(Palette.warning)
            Text(text)
                .font(Typeface.detail)
                .lineSpacing(3)
                .foregroundStyle(Palette.text)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(14)
        .card(border: Palette.warningBorder, padding: EdgeInsets())
        .accessibilityElement(children: .combine)
    }

    // MARK: - Not set up

    private var notSetUp: some View {
        VStack(spacing: 20) {
            Image(systemName: "house")
                .font(.system(size: 56, weight: .light))
                .foregroundStyle(Palette.text)
                .accessibilityHidden(true)

            heading("Connect to Home Assistant",
                    "Enter your Home Assistant address and access token. Add a remote address as well to use the app away from home.")

            if let message = store.setupMessage {
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: "exclamationmark.triangle").foregroundStyle(Palette.warning)
                    Text(message).font(Typeface.detail).foregroundStyle(Palette.text)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(14)
                .card(border: Palette.warningBorder, padding: EdgeInsets())
            }

            NavigationLink { HomeAssistantSettingsView() } label: {
                Text("Set Up Connection")
            }
            .buttonStyle(PrimaryButtonStyle())
            .padding(.top, 10)
        }
    }
}
