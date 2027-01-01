import AuthenticationServices
import SwiftUI

/// The Music tab: what is playing with its controls, then each speaker, to add to the music or
/// take out of it and to set its volume.
struct MusicView: View {
    @Environment(HomeStore.self) private var store
    @Environment(\.screenLayout) private var layout
    @Environment(\.hinge) private var hinge
    @Environment(\.windowSize) private var window

    /// Beside the speakers: as big as an iPad's height allows. The Duo keeps the size that fits it.
    private var wideArtwork: CGFloat {
        hinge == .none ? min(max(window.height * 0.45, 240), 440) : 240
    }

    var body: some View {
        let lead = store.musicCoordinator
        let members = lead.map { Music.group(of: $0, state: store.state) } ?? []
        let playing = Music.nowPlaying(lead.flatMap(store.state))
        Group {
            switch layout {
            case .wide:
                // The iPhone Duo open, or an iPad: the speakers and the music to choose left of the fold,
                // what is playing right of it.
                FoldSplit {
                    FoldPanel {
                        speakers(members: members)
                        chooseMusic
                    }
                } second: {
                    FoldPanel {
                        NowPlayingCard(speaker: lead, playing: playing, artworkSize: wideArtwork)
                    }
                }
            case .table:
                // The iPhone Duo half open on a table: the song above the fold, to be seen from across
                // the room, and the controls and speakers below it, nearest the hand.
                FoldSplit(axis: .vertical) {
                    NowPlayingHeader(playing: playing)
                } second: {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 14) {
                            NowPlayingCard(speaker: lead, playing: playing, showsSong: false)
                            SectionHeading(title: "Playing on", small: true)
                            SpeakerChips(members: members)
                        }
                        .padding(.horizontal, 24)
                        .padding(.bottom, 20)
                    }
                    .scrollBounceBehavior(.basedOnSize)
                }
            case .tall:
                // An iPad held upright: one column, with the artwork large.
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        NowPlayingCard(speaker: lead, playing: playing, artworkSize: 340)
                        speakers(members: members)
                        chooseMusic
                    }
                    .padding(.horizontal, 20)
                    .padding(.bottom, 28)
                    .readableWidth()
                }
            case .compact, .short:
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        NowPlayingCard(speaker: lead, playing: playing)
                        speakers(members: members)
                        chooseMusic
                    }
                    .padding(.horizontal, 20)
                    .padding(.bottom, 28)
                }
            }
        }
        .screenBackground()
        .navigationTitle("Music")
        .navigationBarTitleDisplayMode(.inline)
    }

    /// Each speaker, to add to the music or take out of it, and its volume.
    @ViewBuilder private func speakers(members: [String]) -> some View {
        SectionHeading(title: "Playing on", small: true)
        CardRows {
            ForEach(Music.speakers, id: \.self) { speaker in
                let isIn = members.contains(speaker)
                MusicSpeakerRow(speaker: speaker, isIn: isIn, isOnlySpeaker: isIn && members.count == 1)
            }
        }
    }

    private var chooseMusic: some View {
        NavigationLink {
            ChooseMusicView()
        } label: {
            Text("Choose music from Spotify")
        }
        .buttonStyle(PrimaryButtonStyle())
        .padding(.top, 4)
    }
}

/// The song, large, with its artwork beside it: the top half of Music on a phone standing on a table.
private struct NowPlayingHeader: View {
    @Environment(HomeStore.self) private var store
    let playing: NowPlaying

    var body: some View {
        HStack(spacing: 24) {
            Artwork(url: store.artworkURL(playing.picture), size: 240, radius: 18)
            VStack(alignment: .leading, spacing: 8) {
                Text("Now playing")
                    .font(Typeface.caption)
                    .textCase(.uppercase)
                    .foregroundStyle(Palette.secondary)
                Text(playing.title ?? playing.source ?? "Nothing playing")
                    .font(.system(size: 30, weight: .semibold))
                    .foregroundStyle(Palette.text)
                    .lineLimit(3)
                if let artist = playing.artist {
                    Text(artist).font(.system(size: 17, weight: .medium)).foregroundStyle(Palette.secondary)
                }
                if let album = playing.album {
                    Text(album).font(.system(size: 15)).foregroundStyle(Palette.secondary).lineLimit(2)
                }
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 24)
        .frame(maxHeight: .infinity)
    }
}

/// The speakers as chips, filled when the music plays on them. The last one playing cannot be taken
/// out; the pause button stops the music.
private struct SpeakerChips: View {
    @Environment(HomeStore.self) private var store
    let members: [String]

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 130), spacing: 8)], spacing: 8) {
            ForEach(Music.speakers, id: \.self) { speaker in
                let isIn = members.contains(speaker)
                SpeakerChip(name: Music.name(of: speaker, state: store.state),
                            model: Music.model(of: speaker, models: store.speakerModels),
                            isOn: isIn) {
                    store.setMusic(on: speaker, !isIn)
                }
                .disabled((isIn && members.count == 1) || !store.isAvailable(speaker))
            }
        }
    }
}

/// The artwork, song and artist, how far in it is, and previous, play or pause, and next.
private struct NowPlayingCard: View {
    @Environment(HomeStore.self) private var store
    let speaker: String?
    let playing: NowPlaying
    var artworkSize: CGFloat = 140
    /// The artwork, song and artist; off where they are shown above the card.
    var showsSong = true

    var body: some View {
        VStack(spacing: 0) {
            if showsSong {
                Artwork(url: store.artworkURL(playing.picture), size: artworkSize, radius: 14)
                VStack(spacing: 2) {
                    Text(playing.title ?? playing.source ?? "Nothing playing")
                        .font(.system(size: 20, weight: .bold))
                        .foregroundStyle(Palette.text)
                        .lineLimit(1)
                    HStack(spacing: 6) {
                        if playing.source == "Spotify" {
                            Circle().fill(Palette.spotify).frame(width: 7, height: 7).accessibilityHidden(true)
                        }
                        Text(subtitle).font(.system(size: 15)).foregroundStyle(Palette.secondary).lineLimit(1)
                    }
                }
                .padding(.top, 12)
                .accessibilityElement(children: .combine)
            }

            if playing.duration != nil {
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    let position = playing.position(at: context.date) ?? 0
                    VStack(spacing: 4) {
                        LevelBar(fraction: playing.fraction(at: context.date) ?? 0)
                        HStack {
                            Text(Music.clock(position))
                            Spacer()
                            Text("-" + Music.clock((playing.duration ?? 0) - position))
                        }
                        .font(.system(size: 11).monospacedDigit())
                        .foregroundStyle(Palette.secondary)
                    }
                }
                .padding(.top, 10)
                .accessibilityHidden(true)
            }

            HStack(spacing: 14) {
                ModeButton(systemImage: "shuffle", isOn: playing.shuffle == true) {
                    if let speaker, let shuffle = playing.shuffle { store.setShuffle(!shuffle, on: speaker) }
                }
                .disabled(playing.shuffle == nil)
                .accessibilityLabel("Shuffle")
                .accessibilityValue(playing.shuffle == true ? "On" : "Off")
                Button { if let speaker { store.previousTrack(speaker) } } label: {
                    Image(systemName: "backward.fill").font(.system(size: 22)).frame(width: 44, height: 44)
                }
                .accessibilityLabel("Previous")
                Button { if let speaker { store.playPause(speaker) } } label: {
                    Image(systemName: playing.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 22, weight: .semibold))
                        .foregroundStyle(Palette.background)
                        .frame(width: 56, height: 56)
                        .background(Palette.text, in: .circle)
                }
                .accessibilityLabel(playing.isPlaying ? "Pause" : "Play")
                Button { if let speaker { store.nextTrack(speaker) } } label: {
                    Image(systemName: "forward.fill").font(.system(size: 22)).frame(width: 44, height: 44)
                }
                .accessibilityLabel("Next")
                ModeButton(systemImage: playing.repeatMode == .one ? "repeat.1" : "repeat",
                           isOn: playing.repeatMode.map { $0 != .off } ?? false) {
                    if let speaker, let mode = playing.repeatMode { store.setRepeat(mode.next, on: speaker) }
                }
                .disabled(playing.repeatMode == nil)
                .accessibilityLabel("Repeat")
                .accessibilityValue(repeatDescription)
            }
            .buttonStyle(.plain)
            .foregroundStyle(Palette.text)
            .disabled(speaker == nil || playing.isEmpty)
            .opacity(speaker == nil || playing.isEmpty ? 0.4 : 1)
            .padding(.top, 8)
        }
        .frame(maxWidth: .infinity)
        .card(padding: EdgeInsets(top: 16, leading: 16, bottom: 16, trailing: 16))
    }

    private var repeatDescription: String {
        switch playing.repeatMode {
        case .all: "All"
        case .one: "One song"
        default: "Off"
        }
    }

    /// "Artist · Spotify", or what to do when nothing is lined up.
    private var subtitle: String {
        if playing.isEmpty { return speaker == nil ? "The speakers are offline" : "Choose music to start" }
        // A TV or line-in has no song: its name is the title, so it is not said twice.
        let source = playing.title == nil ? nil : playing.source
        let parts = [playing.artist, source].compactMap { $0 }
        return parts.isEmpty ? (playing.album ?? " ") : parts.joined(separator: " · ")
    }
}

/// Shuffle or repeat: grey when off, white with a dot under it when on.
private struct ModeButton: View {
    let systemImage: String
    let isOn: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(isOn ? Palette.text : Palette.secondary)
                .frame(width: 44, height: 44)
                .overlay(alignment: .bottom) {
                    Circle().fill(isOn ? Palette.text : .clear).frame(width: 4, height: 4).padding(.bottom, 4)
                }
                .contentShape(.rect)
        }
    }
}

/// A square picture from Home Assistant, or a music note while there is none.
private struct Artwork: View {
    let url: URL?
    let size: CGFloat
    let radius: CGFloat

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: radius).fill(Palette.divider)
            Image(systemName: "music.note")
                .font(.system(size: size * 0.32))
                .foregroundStyle(Palette.placeholder)
            if let url {
                AsyncImage(url: url) { image in
                    image.resizable().scaledToFill()
                } placeholder: {
                    Color.clear
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(.rect(cornerRadius: radius))
        .accessibilityHidden(true)
    }
}

/// One speaker: a tick to play the music on it or not, its name in Sonos with its model under it,
/// and its volume while it plays.
private struct MusicSpeakerRow: View {
    @Environment(HomeStore.self) private var store
    let speaker: String
    let isIn: Bool
    /// The last speaker playing cannot be unticked; the pause button stops the music.
    let isOnlySpeaker: Bool
    @State private var sliderValue: Double?
    @State private var isSliding = false

    var body: some View {
        let volume = Music.volume(store.state(speaker))
        let isOffline = !store.isAvailable(speaker)
        let name = Music.name(of: speaker, state: store.state)
        let model = Music.model(of: speaker, models: store.speakerModels)
        // VoiceOver says the model too, as two speakers can share a name.
        let spoken = Music.label(of: speaker, state: store.state, models: store.speakerModels)
        HStack(spacing: 8) {
            Button {
                store.setMusic(on: speaker, !isIn)
            } label: {
                Tick(isOn: isIn).frame(width: 44, height: 44).contentShape(.rect)
            }
            .buttonStyle(.plain)
            .disabled(isOnlySpeaker || isOffline)
            .accessibilityLabel(isIn ? "Stop playing on \(spoken)" : "Also play on \(spoken)")

            VStack(alignment: .leading, spacing: 1) {
                Text(name).font(Typeface.title).foregroundStyle(isOffline ? Palette.secondary : Palette.text).lineLimit(1)
                Text(model).font(Typeface.footnote).foregroundStyle(Palette.secondary).lineLimit(1)
            }
            .frame(width: 126, alignment: .leading)
            .accessibilityElement(children: .combine)

            if isIn, let volume {
                Slider(value: Binding(get: { sliderValue ?? Double(volume) },
                                      set: { value in
                                          sliderValue = value
                                          // VoiceOver moves the slider without a drag: send each step.
                                          if !isSliding { commit() }
                                      }),
                       in: 0...100) {
                    Text("\(spoken) volume")
                } onEditingChanged: { editing in
                    isSliding = editing
                    if !editing { commit() }
                }
                .tint(Palette.text)
                Text("\(Int((sliderValue ?? Double(volume)).rounded()))")
                    .font(Typeface.detail.monospacedDigit())
                    .foregroundStyle(Palette.secondary)
                    .frame(width: 26, alignment: .trailing)
                    .accessibilityHidden(true)
            } else {
                Spacer(minLength: 8)
                Text(Music.status(of: speaker, state: store.state))
                    .font(Typeface.detail)
                    .foregroundStyle(Palette.secondary)
                    .lineLimit(1)
            }
        }
        .padding(.leading, -10)
        .frame(minHeight: 56)
        // The slider holds where the finger left it until the speaker reports its new volume.
        .onChange(of: volume) { if !isSliding { sliderValue = nil } }
    }

    private func commit() {
        guard let value = sliderValue else { return }
        store.setVolume(Int(value.rounded()), on: speaker)
    }
}

/// A ring, filled white with a tick when on.
private struct Tick: View {
    let isOn: Bool

    var body: some View {
        ZStack {
            if isOn {
                Circle().fill(Palette.text)
                Image(systemName: "checkmark").font(.system(size: 11, weight: .bold)).foregroundStyle(Palette.background)
            } else {
                Circle().strokeBorder(Palette.placeholder, lineWidth: 1.5)
            }
        }
        .frame(width: 24, height: 24)
    }
}

// MARK: - Choosing music

/// Picks something from Spotify and the speakers to play it on. It lists what Home Assistant's media
/// browser has for the speakers, so Spotify is here once its account is connected in Home Assistant.
/// A playlist or album opens to its songs: "Play all" plays it from the start, and a song plays it
/// from that song. The search field asks Spotify itself, signed in on this phone, as Home Assistant
/// cannot search Spotify; what it finds plays through Home Assistant like the rest.
struct ChooseMusicView: View {
    @Environment(HomeStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @Environment(\.webAuthenticationSession) private var webAuthenticationSession

    private enum Phase { case loading, ready, notConnected, failed }

    @State private var phase = Phase.loading
    /// The kinds of thing to pick from ("Playlists", "Albums"), shown as chips.
    @State private var sections: [MediaItem] = []
    @State private var section: MediaItem?
    /// What has been opened inside the section: an artist, then one of their albums.
    @State private var trail: [MediaItem] = []
    @State private var items: [MediaItem] = []
    @State private var isLoadingItems = false
    /// True when Home Assistant gave an error for the list, not an empty one.
    @State private var itemsFailed = false
    /// The open artist's songs and albums, from Spotify: Home Assistant cannot open a Spotify artist.
    @State private var artistPage: SpotifyResults?
    /// Spotify's error for the open artist. With neither a page nor an error, the screen asks to sign in.
    @State private var artistError: String?
    /// Artists already opened, so going back to one does not ask Spotify again.
    @State private var artistPages: [String: SpotifyResults] = [:]
    /// Counts the lists asked for, so a slow answer cannot replace a newer one.
    @State private var asked = 0
    @State private var picked: MusicPick?
    @State private var speakerIds: Set<String> = []
    @State private var isStarting = false
    @State private var didNotStart = false
    /// True when the list is the Sonos favorites, shown because Spotify is not connected.
    @State private var showsFavorites = false
    /// Spotify in Home Assistant's media browser, so that albums and playlists found by search open there.
    @State private var library: MediaItem?
    @State private var query = ""
    @State private var results: SpotifyResults?
    @State private var searchError: String?
    @State private var isSearching = false
    @State private var isSigningIn = false
    /// True while the keyboard is up for the search field. The play bar then steps aside, so the
    /// results have the room above the keyboard.
    @FocusState private var isTyping: Bool

    /// True while the search field has words in it: the screen shows what they found.
    private var isSearchActive: Bool { !query.trimmingCharacters(in: .whitespaces).isEmpty }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                switch phase {
                case .loading:
                    ProgressView().tint(Palette.secondary).frame(maxWidth: .infinity, minHeight: 160)
                case .failed:
                    Notice(title: "Could not load your music",
                           text: "Home Assistant did not answer. Check the connection and try again.")
                    Button("Try again") { Task { await load() } }.buttonStyle(OutlineButtonStyle(minHeight: 48))
                case .notConnected:
                    Notice(title: "Spotify is not connected",
                           text: "Add your Spotify account in Home Assistant, under Settings, Devices & services. Your playlists then appear here.")
                case .ready where isSearchActive && trail.isEmpty:
                    searchContent
                case .ready:
                    if showsFavorites && !isSearchActive {
                        Notice(title: "Spotify is not connected",
                               text: "These are your Sonos favorites. Add your Spotify account in Home Assistant to pick from Spotify here.")
                    }
                    if sections.count > 1 && !isSearchActive {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(sections) { item in
                                    ChipButton(title: item.title, isOn: item.id == section?.id) {
                                        Task { await open(section: item) }
                                    }
                                }
                            }
                        }
                    }
                    list
                }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 28)
            .readableWidth()
        }
        .screenBackground()
        .navigationTitle("Play from Spotify")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .tabBar)
        .scrollDismissesKeyboard(.immediately)
        .safeAreaInset(edge: .bottom) { if phase == .ready && !isTyping { playBar } }
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search Spotify")
        .searchFocused($isTyping)
        .onSubmit(of: .search) { isTyping = false }
        .autocorrectionDisabled()
        .task { await load() }
        .task(id: query) { await search() }
        .onChange(of: isSearchActive) {
            // Leaving the search goes back to the section it was on.
            guard !isSearchActive, let section else { return }
            trail = []
            Task { await show(section) }
        }
    }

    /// The list on screen: the open playlist, album or folder, else the section (nothing while
    /// search results are on screen).
    private var shown: MediaItem? { trail.last ?? (isSearchActive ? nil : section) }

    // MARK: Search

    @ViewBuilder private var searchContent: some View {
        if !store.isDemo && !store.spotify.isSetUp {
            Notice(title: "Spotify search is not set up",
                   text: "This build has no Spotify client ID. You can still pick from your library.")
        } else if !store.canSearchSpotify {
            Notice(title: "Sign in to Spotify to search",
                   text: "Home Assistant cannot search Spotify, so the app asks Spotify itself. Sign in once on this \(UIDevice.spokenName); the music still plays through Home Assistant.")
            Button(isSigningIn ? "Signing in…" : "Sign in to Spotify") { Task { await signIn() } }
                .buttonStyle(OutlineButtonStyle(minHeight: 48))
                .disabled(isSigningIn)
            if let searchError { warning(searchError) }
        } else if let searchError {
            warning(searchError)
        } else if let results {
            if results.isEmpty && !isSearching {
                Text("Nothing found on Spotify for “\(query.trimmingCharacters(in: .whitespaces))”.")
                    .font(Typeface.detail).foregroundStyle(Palette.secondary)
            }
            resultSection("Songs", results.songs)
            resultSection("Artists", results.artists)
            resultSection("Albums", results.albums)
            resultSection("Playlists", results.playlists)
            if !store.isDemo {
                HStack {
                    Text("Searching as \(store.spotify.name ?? "your Spotify account")")
                        .font(Typeface.footnote).foregroundStyle(Palette.secondary).lineLimit(1)
                    Spacer()
                    Button("Sign out") {
                        store.spotify.signOut()
                        self.results = nil
                    }
                    .font(Typeface.footnote.weight(.semibold))
                    .foregroundStyle(Palette.control)
                }
            }
        } else {
            ProgressView().tint(Palette.secondary).frame(maxWidth: .infinity, minHeight: 120)
        }
    }

    @ViewBuilder private func resultSection(_ title: String, _ found: [MediaItem]) -> some View {
        if !found.isEmpty {
            SectionHeading(title: title, small: true)
            CardRows {
                ForEach(Array(found.enumerated()), id: \.offset) { position, item in
                    row(item, at: position)
                }
            }
        }
    }

    private func warning(_ text: String) -> some View {
        Text(text).font(Typeface.detail).foregroundStyle(Palette.warning).fixedSize(horizontal: false, vertical: true)
    }

    /// Searches a moment after the typing stops. A new word cancels the search before it.
    private func search() async {
        let words = query.trimmingCharacters(in: .whitespaces)
        trail = []
        guard !words.isEmpty else {
            results = nil
            searchError = nil
            return
        }
        guard store.canSearchSpotify else { return }
        try? await Task.sleep(for: .milliseconds(350))
        guard !Task.isCancelled else { return }
        isSearching = true
        do {
            let found = try await store.searchSpotify(words, library: library?.contentId)
            guard !Task.isCancelled else { return }
            results = found
            searchError = nil
        } catch {
            guard !Task.isCancelled else { return }
            results = nil
            searchError = error.localizedDescription
        }
        isSearching = false
    }

    private func signIn() async {
        guard let url = store.spotify.signInURL() else {
            searchError = SpotifyError.notSetUp.localizedDescription
            return
        }
        isSigningIn = true
        defer { isSigningIn = false }
        do {
            let callback = try await webAuthenticationSession.authenticate(
                using: url, callback: .customScheme(SpotifyAuth.callbackScheme), additionalHeaderFields: [:])
            try await store.spotify.finishSignIn(callback)
            searchError = nil
            if let open = trail.last, store.isSpotifyArtist(open) {
                await show(open)
            } else {
                await search()
            }
        } catch SpotifyError.cancelled {
            return
        } catch let error as ASWebAuthenticationSessionError where error.code == .canceledLogin {
            return
        } catch {
            searchError = error.localizedDescription
        }
    }

    @ViewBuilder private var list: some View {
        if isLoadingItems {
            ProgressView().tint(Palette.secondary).frame(maxWidth: .infinity, minHeight: 120)
        } else if let folder = trail.last, store.isSpotifyArtist(folder) {
            artistContent(folder)
        } else if items.isEmpty && trail.isEmpty {
            Text(emptyText).font(Typeface.detail).foregroundStyle(Palette.secondary)
        } else {
            CardRows {
                if let folder = trail.last {
                    backRow(folder)
                    if folder.canPlay { playAllRow(folder) }
                }
                ForEach(Array(items.enumerated()), id: \.offset) { position, item in
                    row(item, at: position)
                }
            }
            if items.isEmpty {
                Text(emptyText).font(Typeface.detail).foregroundStyle(Palette.secondary)
            }
        }
    }

    private func backRow(_ folder: MediaItem) -> some View {
        Button { Task { await back() } } label: {
            HStack(spacing: 8) {
                Image(systemName: "chevron.left").font(.system(size: 13, weight: .semibold))
                Text(folder.title).font(Typeface.title).lineLimit(1)
                Spacer()
            }
            .foregroundStyle(Palette.control)
            .frame(minHeight: 48)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Back from \(folder.title)")
    }

    /// An artist, opened through Spotify: their songs, each played on its own, and their albums.
    @ViewBuilder private func artistContent(_ artist: MediaItem) -> some View {
        CardRows { backRow(artist) }
        if let page = artistPage {
            resultSection("Songs", page.songs)
            resultSection("Albums", page.albums)
            if page.isEmpty {
                Text("Spotify has nothing for this artist.").font(Typeface.detail).foregroundStyle(Palette.secondary)
            }
        } else if let artistError {
            warning(artistError)
        } else if !store.spotify.isSetUp {
            Notice(title: "Spotify is not set up",
                   text: "Home Assistant cannot open Spotify artists, and this build has no Spotify client ID.")
        } else {
            Notice(title: "Sign in to Spotify to open artists",
                   text: "Home Assistant cannot open Spotify artists, so the app asks Spotify itself. Sign in once on this \(UIDevice.spokenName); the music still plays through Home Assistant.")
            Button(isSigningIn ? "Signing in…" : "Sign in to Spotify") { Task { await signIn() } }
                .buttonStyle(OutlineButtonStyle(minHeight: 48))
                .disabled(isSigningIn)
            if let searchError { warning(searchError) }
        }
    }

    /// Picks the opened playlist or album, to play from its first song.
    private func playAllRow(_ folder: MediaItem) -> some View {
        let isOn = picked?.picks(folder, in: nil) == true
        return Button {
            picked = MusicPick(item: folder)
            didNotStart = false
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "play.fill")
                    .font(.system(size: 15))
                    .foregroundStyle(Palette.background)
                    .frame(width: 40, height: 40)
                    .background(Palette.text, in: .rect(cornerRadius: 6))
                VStack(alignment: .leading, spacing: 1) {
                    Text("Play all").font(Typeface.title).foregroundStyle(Palette.text)
                    Text(songCount).font(Typeface.footnote).foregroundStyle(Palette.secondary).lineLimit(1)
                }
                Spacer(minLength: 8)
                Tick(isOn: isOn)
            }
            .frame(minHeight: 56)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    /// Home Assistant lists at most 100 songs of a playlist (one page from Spotify), though the
    /// whole playlist plays.
    private var songCount: String {
        let songs = items.filter(\.canPlay).count
        if songs == 0 { return "From the first song" }
        if songs >= 100 { return "100 songs or more" }
        return songs == 1 ? "1 song" : "\(songs) songs"
    }

    private func row(_ item: MediaItem, at position: Int) -> some View {
        let isOn = !item.canExpand && picked?.picks(item, in: shown?.canPlay == true ? shown : nil) == true
        return Button { Task { await tap(item, at: position) } } label: {
            HStack(spacing: 12) {
                if item.thumbnail == nil && item.mediaClass == "track" && ["album", "playlist"].contains(shown?.mediaClass) {
                    // An album's songs come without artwork: their number instead.
                    Text("\(position + 1)")
                        .font(Typeface.detail.monospacedDigit())
                        .foregroundStyle(Palette.secondary)
                        .frame(width: 40)
                        .accessibilityHidden(true)
                } else {
                    Artwork(url: store.artworkURL(item.thumbnail), size: 40, radius: 6)
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text(item.title).font(Typeface.title).foregroundStyle(Palette.text).lineLimit(1)
                    if let detail = item.subtitle ?? item.kind {
                        Text(detail).font(Typeface.footnote).foregroundStyle(Palette.secondary).lineLimit(1)
                    }
                }
                Spacer(minLength: 8)
                if item.canExpand {
                    Chevron()
                } else if item.canPlay {
                    Tick(isOn: isOn)
                }
            }
            .frame(minHeight: 56)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private var emptyText: String {
        if itemsFailed { return "Home Assistant could not open this." }
        // Since February 2026 Spotify lists the songs only of playlists the account made.
        if shown?.mediaClass == "playlist" {
            return "Spotify lists the songs only of playlists you made. Play all plays this one from the start."
        }
        return "Nothing here yet."
    }

    /// The speakers to play on, and the button that starts it.
    private var playBar: some View {
        let chosen = Music.speakers.filter(speakerIds.contains)
        let labels = chosen.map { Music.label(of: $0, state: store.state, models: store.speakerModels) }
        return VStack(alignment: .leading, spacing: 10) {
            Text("Play on").font(Typeface.caption).foregroundStyle(Palette.secondary)
            // Two to a line, each with its model under its name, so four fit and two speakers with
            // the same name can be told apart.
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                ForEach(Music.speakers, id: \.self) { speaker in
                    let isOn = speakerIds.contains(speaker)
                    SpeakerChip(name: Music.name(of: speaker, state: store.state),
                                model: Music.shortModel(Music.model(of: speaker, models: store.speakerModels)),
                                isOn: isOn) {
                        if isOn { speakerIds.remove(speaker) } else { speakerIds.insert(speaker) }
                    }
                    .disabled(!store.isAvailable(speaker))
                }
            }
            if didNotStart {
                Text("That did not start. Check the speakers and try again.")
                    .font(Typeface.detail)
                    .foregroundStyle(Palette.warning)
            }
            Button {
                Task { await start(on: chosen) }
            } label: {
                Text(isStarting ? "Starting…" : Music.playTitle(labels)).lineLimit(1)
            }
            .buttonStyle(PrimaryButtonStyle())
            .disabled(picked == nil || chosen.isEmpty || isStarting)
        }
        .padding(.horizontal, 20)
        .padding(.top, 14)
        .padding(.bottom, 10)
        .readableWidth()
        .background(Palette.background)
        .overlay(alignment: .top) { Rectangle().fill(Palette.divider).frame(height: 1) }
    }

    // MARK: Loading

    private func load() async {
        phase = .loading
        if speakerIds.isEmpty {
            // The speakers already playing, else the first that can be reached.
            let members = store.musicCoordinator.map { Music.group(of: $0, state: store.state) } ?? []
            let playing = Music.speakers.filter(members.contains)
            speakerIds = Set(playing.isEmpty ? Array(Music.speakers.filter(store.isAvailable).prefix(1)) : playing)
        }
        guard let top = await store.browseMedia(nil) else {
            phase = .failed
            return
        }
        if let spotify = Music.spotify(in: top) {
            library = spotify
            let children = await store.browseMedia(spotify) ?? []
            let folders = children.filter { $0.canExpand && !$0.canPlay }
            showsFavorites = false
            if folders.isEmpty {
                sections = []
                section = spotify
                items = children
            } else {
                sections = folders
                await open(section: folders.first { $0.title.lowercased().contains("playlist") } ?? folders[0])
            }
            phase = .ready
        } else if let favorites = Music.favorites(in: top) {
            showsFavorites = true
            sections = []
            await open(section: favorites)
            phase = .ready
        } else {
            phase = .notConnected
        }
    }

    private func open(section item: MediaItem) async {
        section = item
        trail = []
        await show(item)
    }

    private func show(_ item: MediaItem) async {
        asked += 1
        let mine = asked
        artistPage = nil
        artistError = nil
        if store.isSpotifyArtist(item) {
            await showArtist(item, asked: mine)
            return
        }
        isLoadingItems = true
        let found = await store.browseMedia(item)
        guard mine == asked else { return }
        items = found ?? []
        itemsFailed = found == nil
        isLoadingItems = false
    }

    private func showArtist(_ artist: MediaItem, asked mine: Int) async {
        items = []
        itemsFailed = false
        if let page = artistPages[artist.id] {
            artistPage = page
            return
        }
        // Not signed in: the screen offers the sign-in.
        guard store.canSearchSpotify else { return }
        isLoadingItems = true
        defer { if mine == asked { isLoadingItems = false } }
        do {
            let page = try await store.spotifyArtist(artist, library: library?.contentId)
            guard mine == asked else { return }
            artistPages[artist.id] = page
            artistPage = page
        } catch SpotifyError.signedOut {
            // Spotify signed this phone out; the screen offers the sign-in again.
        } catch {
            guard mine == asked else { return }
            artistError = error.localizedDescription
        }
    }

    /// Opens a playlist, album or folder; picks a song, inside the open playlist or album when
    /// there is one.
    private func tap(_ item: MediaItem, at position: Int) async {
        if item.canExpand {
            isTyping = false
            trail.append(item)
            await show(item)
        } else if item.canPlay {
            picked = Music.pick(item, at: position, in: shown)
            didNotStart = false
            isTyping = false
        }
    }

    private func back() async {
        guard !trail.isEmpty else { return }
        trail.removeLast()
        if let parent = trail.last {
            await show(parent)
        } else if !isSearchActive, let section {
            await show(section)
        }
    }

    private func start(on speakers: [String]) async {
        guard let picked else { return }
        isStarting = true
        didNotStart = false
        let started = await store.play(picked, on: speakers)
        isStarting = false
        if started { dismiss() } else { didNotStart = true }
    }
}

/// A speaker to play on: its name with its model under it, filled white when on.
private struct SpeakerChip: View {
    let name: String
    let model: String
    let isOn: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 0) {
                Text(name).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                Text(model).font(.system(size: 11)).opacity(0.75).lineLimit(1)
            }
            .foregroundStyle(isOn ? Palette.background : Palette.control)
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(isOn ? Palette.text : .clear, in: .capsule)
            .overlay(Capsule().strokeBorder(isOn ? Palette.text : Palette.border, lineWidth: 1))
            .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// A few words in a card, for when there is nothing to list.
private struct Notice: View {
    let title: String
    let text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(Typeface.title).foregroundStyle(Palette.text)
            Text(text).font(Typeface.detail).foregroundStyle(Palette.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .card(padding: EdgeInsets(top: 14, leading: 14, bottom: 14, trailing: 14))
    }
}
