import Foundation

/// How a speaker repeats what it plays. Home Assistant's `repeat` attribute and `repeat_set` use
/// these words.
enum RepeatMode: String, CaseIterable {
    case off, all, one

    /// What the repeat button sets next: off, all, one, then off again.
    var next: RepeatMode {
        switch self {
        case .off: .all
        case .all: .one
        case .one: .off
        }
    }
}

/// What a speaker, or the group it leads, is playing.
struct NowPlaying: Equatable {
    var title: String?
    var artist: String?
    var album: String?
    /// Where the music comes from, when the speaker says: "Spotify", "TV", "Line-in".
    var source: String?
    var isPlaying = false
    /// The track's length in seconds.
    var duration: TimeInterval?
    /// How far in the track was at `positionAt`.
    var position: TimeInterval?
    var positionAt: Date?
    /// The artwork's address: a path on Home Assistant, or a whole address.
    var picture: String?
    /// Shuffle and repeat, when the speaker reports them. A speaker in a group reports its leader's.
    var shuffle: Bool?
    var repeatMode: RepeatMode?

    /// True when the speaker has nothing lined up to play.
    var isEmpty: Bool { title == nil && artist == nil && source == nil }

    /// How far in the track is at `now`: it moves on while playing and stops at the end.
    func position(at now: Date) -> TimeInterval? {
        guard var position else { return nil }
        if isPlaying, let positionAt { position += now.timeIntervalSince(positionAt) }
        return min(max(position, 0), duration ?? .greatestFiniteMagnitude)
    }

    /// The played share of the track, 0 to 1, when its length is known.
    func fraction(at now: Date) -> Double? {
        guard let duration, duration > 0, let position = position(at: now) else { return nil }
        return position / duration
    }
}

/// What to send so that a chosen set of speakers plays together.
struct GroupChange: Equatable {
    /// The speaker the others follow; music is started on this one.
    let coordinator: String
    /// Speakers to take out of a group first.
    let unjoin: [String]
    /// Speakers to add to the coordinator's group.
    let join: [String]
}

/// Something in Home Assistant's media browser: a playlist, an album, a track, or a folder of them.
struct MediaItem: Identifiable, Equatable {
    let title: String
    /// "playlist", "album", "track", "artist", "directory"…
    let mediaClass: String?
    let contentType: String
    let contentId: String
    let canPlay: Bool
    let canExpand: Bool
    let thumbnail: String?
    var children: [MediaItem] = []
    /// What to say under the title in place of `kind`, such as a song's artist. Spotify's search
    /// gives one; Home Assistant's media browser does not.
    var subtitle: String? = nil

    var id: String { contentType + "|" + contentId }

    /// "Playlist" under a playlist's name; nothing for a plain folder or a track.
    var kind: String? {
        guard let mediaClass, !["directory", "app", "channel", "track"].contains(mediaClass) else { return nil }
        return mediaClass.replacingOccurrences(of: "_", with: " ").capitalized
    }

    init(title: String, mediaClass: String? = nil, contentType: String, contentId: String, canPlay: Bool = true,
         canExpand: Bool = false, thumbnail: String? = nil, children: [MediaItem] = [], subtitle: String? = nil) {
        self.title = title
        self.mediaClass = mediaClass
        self.contentType = contentType
        self.contentId = contentId
        self.canPlay = canPlay
        self.canExpand = canExpand
        self.thumbnail = thumbnail
        self.children = children
        self.subtitle = subtitle
    }

    /// Reads a `media_player/browse_media` result, with its children one level down.
    init?(json: [String: Any]) {
        guard let title = json["title"] as? String else { return nil }
        self.title = title
        mediaClass = json["media_class"] as? String
        contentType = json["media_content_type"] as? String ?? ""
        contentId = json["media_content_id"] as? String ?? ""
        canPlay = json["can_play"] as? Bool ?? false
        canExpand = json["can_expand"] as? Bool ?? false
        thumbnail = json["thumbnail"] as? String
        children = (json["children"] as? [[String: Any]] ?? []).compactMap(MediaItem.init(json:))
    }
}

/// What the Choose music screen starts: a playlist, album or song on its own, or a playlist or
/// album from one of its tracks.
struct MusicPick: Equatable {
    /// The song, or the whole playlist or album.
    let item: MediaItem
    /// The playlist or album `item` was picked in, which then plays from `position`.
    var container: MediaItem? = nil
    /// Where `item` is in `container`, counting from 0, as `sonos.play_queue` counts.
    var position = 0

    /// Whether this is `item` picked inside `container` (or on its own, for nil).
    func picks(_ item: MediaItem, in container: MediaItem?) -> Bool {
        self.item.id == item.id && self.container?.id == container?.id
    }
}

/// The rules of the Music screen, kept apart from the store so they can be tested.
enum Music {
    typealias Lookup = (String) -> EntityState?

    /// The speakers, one row each, in the order the house lists them.
    static let speakers = HouseConfig.speakers

    static func isAvailable(_ state: EntityState?) -> Bool {
        guard let state else { return false }
        return state.state != "unavailable" && state.state != "unknown"
    }

    static func isPlaying(_ state: EntityState?) -> Bool {
        state?.state == "playing" || state?.state == "buffering"
    }

    // MARK: Names

    /// The speaker's name in the Sonos app. Home Assistant names each Sonos player after its room in
    /// Sonos, so a rename there carries over. Until the speaker is seen, the floor plan's room.
    static func name(of speaker: String, state: Lookup) -> String {
        if let name = state(speaker)?.attributes["friendly_name"] as? String, !name.isEmpty { return name }
        let room = HouseConfig.placedDevices.first { $0.device.entityId == speaker }?.room
        return room.flatMap { HouseLayout.room(id: $0)?.0.name } ?? speaker
    }

    /// What the speaker is ("Sonos Era 100"): from Home Assistant's device registry once it has
    /// answered (`models`), else `HouseConfig.speakerModels`.
    static func model(of speaker: String, models: [String: String]) -> String {
        models[speaker] ?? HouseConfig.speakerModels[speaker] ?? "Speaker"
    }

    /// The name where there is no room for the model underneath, such as the Play button. Two
    /// speakers can share a name in Sonos (both Kitchen speakers are "Kitchen"); then the model
    /// tells them apart: "Kitchen (Era 100)".
    static func label(of speaker: String, state: Lookup, models: [String: String], among all: [String] = speakers) -> String {
        let name = name(of: speaker, state: state)
        let shared = all.contains { $0 != speaker && self.name(of: $0, state: state) == name }
        guard shared else { return name }
        return "\(name) (\(shortModel(model(of: speaker, models: models))))"
    }

    /// "Era 100" for "Sonos Era 100".
    static func shortModel(_ model: String) -> String {
        model.hasPrefix("Sonos ") ? String(model.dropFirst("Sonos ".count)) : model
    }

    /// "Sonos Era 100", from a device's maker and model. The maker is left off when the model
    /// already starts with it.
    static func modelName(manufacturer: String?, model: String?) -> String? {
        guard let model = model?.trimmingCharacters(in: .whitespaces), !model.isEmpty else { return nil }
        guard let manufacturer, !manufacturer.isEmpty, !model.lowercased().hasPrefix(manufacturer.lowercased()) else {
            return model
        }
        return "\(manufacturer) \(model)"
    }

    /// Each speaker's model, from Home Assistant's entity registry (`config/entity_registry/get_entries`,
    /// which gives each entity's device) and device registry (`config/device_registry/list`).
    static func speakerModels(entries: [String: Any], devices: [[String: Any]]) -> [String: String] {
        var byDevice: [String: String] = [:]
        for device in devices {
            guard let id = device["id"] as? String,
                  let name = modelName(manufacturer: device["manufacturer"] as? String, model: device["model"] as? String)
            else { continue }
            byDevice[id] = name
        }
        var models: [String: String] = [:]
        for (entityId, entry) in entries {
            guard let deviceId = (entry as? [String: Any])?["device_id"] as? String, let model = byDevice[deviceId] else { continue }
            models[entityId] = model
        }
        return models
    }

    // MARK: Groups

    /// The speakers playing together with `speaker`, the one that leads them first. A speaker on
    /// its own is a group of one.
    static func group(of speaker: String, state: Lookup) -> [String] {
        let members = state(speaker)?.attributes["group_members"] as? [String] ?? []
        return members.contains(speaker) ? members : [speaker]
    }

    /// The speaker the Music screen shows and controls: the one leading the first group that is
    /// playing, else the first that is paused, else the first that can be reached. `preferred`, the
    /// speaker music was last started on from the app, comes first while it has music, so that
    /// starting something on one speaker does not leave the screen on another's music.
    static func coordinator(preferred: String? = nil, speakers: [String] = HouseConfig.speakers, state: Lookup) -> String? {
        let kept = preferred.flatMap { isPlaying(state($0)) || state($0)?.state == "paused" ? $0 : nil }
        let chosen = kept ?? speakers.first { isPlaying(state($0)) }
            ?? speakers.first { state($0)?.state == "paused" }
            ?? speakers.first { isAvailable(state($0)) }
        return chosen.flatMap { group(of: $0, state: state).first }
    }

    /// A speaker's volume, 0 to 100.
    static func volume(_ state: EntityState?) -> Int? {
        guard isAvailable(state), let level = state?.attributes["volume_level"] as? NSNumber else { return nil }
        return Int((level.doubleValue * 100).rounded())
    }

    /// What a speaker outside the music is doing: "Offline", "Playing TV", "Not playing".
    static func status(of speaker: String, state: Lookup) -> String {
        let current = state(speaker)
        guard isAvailable(current) else { return "Offline" }
        guard isPlaying(current) else { return "Not playing" }
        let playing = nowPlaying(current)
        return (playing.title ?? playing.source).map { "Playing \($0)" } ?? "Playing something else"
    }

    static func nowPlaying(_ state: EntityState?) -> NowPlaying {
        guard let state, isAvailable(state) else { return NowPlaying() }
        let attributes = state.attributes
        func text(_ key: String) -> String? {
            (attributes[key] as? String).flatMap { $0.isEmpty ? nil : $0 }
        }
        return NowPlaying(
            title: text("media_title"),
            artist: text("media_artist"),
            album: text("media_album_name"),
            source: source(attributes),
            isPlaying: isPlaying(state),
            duration: (attributes["media_duration"] as? NSNumber)?.doubleValue,
            position: (attributes["media_position"] as? NSNumber)?.doubleValue,
            positionAt: (attributes["media_position_updated_at"] as? String).flatMap(ISO8601DateFormatter.haDate),
            picture: text("entity_picture"),
            shuffle: attributes["shuffle"] as? Bool,
            repeatMode: text("repeat").flatMap(RepeatMode.init(rawValue:)))
    }

    /// Where the music comes from. Sonos puts the service in the track's address
    /// ("x-sonos-spotify:spotify%3atrack…"); a TV or line-in is its `source`.
    static func source(_ attributes: [String: Any]) -> String? {
        if let id = attributes["media_content_id"] as? String, id.lowercased().contains("spotify") { return "Spotify" }
        return (attributes["source"] as? String).flatMap { $0.isEmpty ? nil : $0 }
    }

    /// Seconds as a clock: 84 → "1:24", 3723 → "1:02:03".
    static func clock(_ seconds: TimeInterval) -> String {
        let total = Int(max(seconds, 0).rounded(.down))
        let (hours, minutes, rest) = (total / 3600, total % 3600 / 60, total % 60)
        let padded = rest < 10 ? "0\(rest)" : "\(rest)"
        if hours == 0 { return "\(minutes):\(padded)" }
        return "\(hours):\(minutes < 10 ? "0" : "")\(minutes):\(padded)"
    }

    /// What to send so that exactly `speakers` play together. The speaker already leading the music
    /// keeps leading when it is one of them, so what is playing carries on. Nil when none of them
    /// can be reached.
    static func change(to speakers: [String], state: Lookup) -> GroupChange? {
        let wanted = speakers.filter { isAvailable(state($0)) }
        guard let first = wanted.first else { return nil }
        let current = coordinator(state: state)
        let lead = current.flatMap { wanted.contains($0) ? $0 : nil } ?? first
        let members = group(of: lead, state: state)
        guard members.first == lead else {
            // It follows another speaker: it leaves that group, then the others join it.
            return GroupChange(coordinator: lead, unjoin: [lead], join: wanted.filter { $0 != lead })
        }
        return GroupChange(coordinator: lead, unjoin: members.filter { !wanted.contains($0) },
                           join: wanted.filter { !members.contains($0) })
    }

    // MARK: Choosing music

    /// Spotify in a speaker's media browser. It is there once a Spotify account is connected in
    /// Home Assistant.
    static func spotify(in items: [MediaItem]) -> MediaItem? {
        items.first { item in
            item.title.lowercased().contains("spotify") || item.contentType.lowercased().hasPrefix("spotify")
                || item.contentId.lowercased().hasPrefix("spotify")
        }
    }

    /// The Sonos favorites in a speaker's media browser.
    static func favorites(in items: [MediaItem]) -> MediaItem? {
        items.first { $0.title.lowercased().contains("favorites") || $0.contentType == "favorites" }
    }

    /// What tapping a song in an opened list picks: the song inside its playlist or album, so the
    /// rest follows it, or the song alone when the list cannot be played as a whole (Liked songs,
    /// Top Tracks).
    static func pick(_ item: MediaItem, at position: Int, in list: MediaItem?) -> MusicPick {
        guard let list, list.canPlay else { return MusicPick(item: item) }
        return MusicPick(item: item, container: list, position: position)
    }

    /// Whether a speaker is now playing `title`, the song just asked for. Sonos and Spotify name a
    /// song the same way, give or take case.
    static func isPlaying(title: String, on state: EntityState?) -> Bool {
        guard let playing = nowPlaying(state).title else { return false }
        return playing.compare(title, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame
    }

    /// "Play in Kitchen (Era 100)", "Play on 2 speakers".
    static func playTitle(_ labels: [String]) -> String {
        switch labels.count {
        case 0: return "Choose a speaker"
        case 1: return "Play in \(labels[0])"
        default: return "Play on \(labels.count) speakers"
        }
    }
}

/// Demo mode's music: made-up songs, a made-up Spotify library whose playlists and albums open to
/// their songs, and the speakers' models.
enum DemoMusic {
    struct Track: Equatable {
        let title: String
        let artist: String
        let album: String
        let duration: TimeInterval
    }

    /// Every made-up song, three to an album.
    static let catalog = [
        Track(title: "Harbor Lights", artist: "The Low Tides", album: "Slow Water", duration: 220),
        Track(title: "Undertow", artist: "The Low Tides", album: "Slow Water", duration: 205),
        Track(title: "Pier at Dusk", artist: "The Low Tides", album: "Slow Water", duration: 248),
        Track(title: "Paper Lanterns", artist: "Juniper Vale", album: "Night Garden", duration: 198),
        Track(title: "Moth Song", artist: "Juniper Vale", album: "Night Garden", duration: 176),
        Track(title: "Fern Light", artist: "Juniper Vale", album: "Night Garden", duration: 231),
        Track(title: "Second Cup", artist: "Marlowe & Finch", album: "Morning Light", duration: 241),
        Track(title: "Toast and Honey", artist: "Marlowe & Finch", album: "Morning Light", duration: 189),
        Track(title: "Window Seat", artist: "Marlowe & Finch", album: "Morning Light", duration: 214),
        Track(title: "Northbound", artist: "Ada Reyes", album: "Maps", duration: 187),
        Track(title: "Compass Rose", artist: "Ada Reyes", album: "Maps", duration: 222),
        Track(title: "Paper Mountains", artist: "Ada Reyes", album: "Maps", duration: 199),
        Track(title: "Stoop Song", artist: "Cobble Hill Quartet", album: "Stoop Sessions", duration: 263),
        Track(title: "Brownstone", artist: "Cobble Hill Quartet", album: "Stoop Sessions", duration: 237),
        Track(title: "Fire Escape", artist: "Cobble Hill Quartet", album: "Stoop Sessions", duration: 201),
    ]

    /// Each playlist's songs, by their place in `catalog`.
    static let playlists: [(title: String, tracks: [Int])] = [
        ("Road Trip", [0, 3, 6, 9, 12, 1, 4]),
        ("Discover Weekly", [10, 2, 13, 5, 8]),
        ("Daily Mix 1", [6, 7, 8, 0, 1]),
        ("Sunday Kitchen", [6, 0, 3, 9, 12, 7]),
        ("Dinner Party", [1, 4, 14, 11, 2]),
        ("Dance Party", [13, 10, 5, 8, 14, 3]),
    ]

    static let albums = ["Slow Water", "Night Garden", "Morning Light", "Maps", "Stoop Sessions"]

    /// What the device registry would say each speaker is.
    static let models = [
        "media_player.living_room": "Sonos Amp",
        "media_player.kitchen": "Sonos Amp",
        "media_player.kitchen_2": "Sonos Era 100",
        "media_player.bedroom": "Sonos Era 300",
    ]

    /// Each speaker's volume to start with, in `HouseConfig.speakers` order.
    static let volumes = [0.35, 0.30, 0.30, 0.20]

    /// The playlist the demo house is playing when it starts.
    static let startingPlaylist = playlistId("Sunday Kitchen")

    static func playlistId(_ title: String) -> String { "spotify://demo/playlist/\(title)" }
    static func albumId(_ title: String) -> String { "spotify://demo/album/\(title)" }
    static func trackId(_ index: Int) -> String { "spotify://demo/track/\(index)" }

    /// The songs that `contentId` plays, by their place in `catalog`: a playlist's or album's in
    /// order, or the one song. Anything else (a Sonos favorite) plays the whole catalog.
    static func tracks(of contentId: String) -> [Int] {
        if let playlist = playlists.first(where: { playlistId($0.title) == contentId }) { return playlist.tracks }
        if let album = albums.first(where: { albumId($0) == contentId }) {
            return catalog.indices.filter { catalog[$0].album == album }
        }
        let trackPrefix = "spotify://demo/track/"
        if contentId.hasPrefix(trackPrefix), let index = Int(contentId.dropFirst(trackPrefix.count)), catalog.indices.contains(index) {
            return [index]
        }
        return Array(catalog.indices)
    }

    /// The attributes a speaker gives for song `position` (from 0) of what `queue` plays, `seconds`
    /// into it at `now`. `queue_position` counts from 1, as Sonos reports it.
    static func media(queue: String, position: Int = 0, seconds: TimeInterval = 0, now: Date = Date()) -> [String: Any] {
        let lined = tracks(of: queue)
        let place = ((position % lined.count) + lined.count) % lined.count
        let index = lined[place]
        let track = catalog[index]
        return [
            "media_title": track.title, "media_artist": track.artist, "media_album_name": track.album,
            "media_duration": track.duration, "media_position": seconds,
            "media_position_updated_at": ISO8601DateFormatter.ha.string(from: now),
            "media_content_id": "x-sonos-spotify:spotify:track:demo\(index)",
            "queue_position": place + 1, "queue_size": lined.count, "demo_queue": queue,
        ]
    }

    /// The attributes that describe what is playing, which a speaker loses when it stops.
    static let mediaKeys: Set<String> = [
        "media_title", "media_artist", "media_album_name", "media_duration", "media_position",
        "media_position_updated_at", "media_content_id", "queue_position", "queue_size", "demo_queue",
    ]

    /// What a speaker has lined up and where it is in it, from its attributes.
    static func place(_ attributes: [String: Any]) -> (queue: String, position: Int)? {
        guard let queue = attributes["demo_queue"] as? String, let position = attributes["queue_position"] as? Int else { return nil }
        return (queue, position - 1)
    }

    /// Where a speaker goes next in a queue of `count` songs, from `position`: `step` on (back for
    /// -1), wrapping round. With shuffle on, any other song. When a song `ended` by itself, repeat
    /// one plays it again, and repeat off stops after the last song (nil).
    static func nextPosition(from position: Int, count: Int, step: Int = 1, shuffle: Bool = false,
                             repeatMode: RepeatMode = .all, ended: Bool = false) -> Int? {
        guard count > 0 else { return nil }
        if ended && repeatMode == .one { return position }
        if shuffle && count > 1 {
            let others = (0..<count).filter { $0 != position }
            return others.randomElement()
        }
        let next = position + step
        if ended && repeatMode == .off && next >= count { return nil }
        return ((next % count) + count) % count
    }

    /// Demo mode's Spotify search: songs whose title, artist or album has `query` in it, and albums
    /// and playlists whose name (or artist) does.
    static func search(_ query: String) -> SpotifyResults {
        let words = query.trimmingCharacters(in: .whitespaces)
        guard !words.isEmpty else { return SpotifyResults() }
        func has(_ text: String) -> Bool { text.range(of: words, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
        let songs = catalog.indices.filter { has(catalog[$0].title) || has(catalog[$0].artist) || has(catalog[$0].album) }
            .map { index in
                var song = track(index)
                song.subtitle = catalog[index].artist
                return song
            }
        let found = albums.filter { album in has(album) || catalog.contains { $0.album == album && has($0.artist) } }
            .map { title in
                var item = album(title)
                item.subtitle = "Album · " + (catalog.first { $0.album == title }?.artist ?? "")
                return item
            }
        let artists = Array(Set(catalog.map(\.artist))).sorted().filter(has).map { name in
            var item = artist(name)
            item.subtitle = "Artist"
            return item
        }
        let lists = playlists.map(\.title).filter(has).map { title in
            var item = playlist(title)
            item.subtitle = "Playlist · Spotify"
            return item
        }
        return SpotifyResults(songs: songs, artists: artists, albums: found, playlists: lists)
    }

    /// Demo mode's artist page, as the app builds it from Spotify: their songs, then their albums.
    static func artistPage(_ name: String) -> SpotifyResults {
        let songs = catalog.indices.filter { catalog[$0].artist == name }.map { index in
            var song = track(index)
            song.subtitle = catalog[index].album
            return song
        }
        let found = Array(Set(catalog.filter { $0.artist == name }.map(\.album))).sorted().map { title in
            var item = album(title)
            item.subtitle = "Album"
            return item
        }
        return SpotifyResults(songs: songs, albums: found)
    }

    /// What the media browser shows at `item`; the top of it for nil.
    static func children(of item: MediaItem?) -> [MediaItem] {
        guard let item else { return [spotify] }
        return find(item.id, in: [spotify])?.children ?? []
    }

    private static func find(_ id: String, in items: [MediaItem]) -> MediaItem? {
        for item in items {
            if item.id == id { return item }
            if let found = find(id, in: item.children) { return found }
        }
        return nil
    }

    private static func folder(_ title: String, _ id: String, _ children: [MediaItem]) -> MediaItem {
        MediaItem(title: title, mediaClass: "directory", contentType: "spotify://\(id)", contentId: "spotify://demo/\(id)",
                  canPlay: false, canExpand: true, children: children)
    }

    private static func track(_ index: Int) -> MediaItem {
        MediaItem(title: catalog[index].title, mediaClass: "track", contentType: "spotify://track", contentId: trackId(index))
    }

    private static func playlist(_ title: String) -> MediaItem {
        MediaItem(title: title, mediaClass: "playlist", contentType: "spotify://playlist", contentId: playlistId(title),
                  canExpand: true, children: tracks(of: playlistId(title)).map(track))
    }

    private static func album(_ title: String) -> MediaItem {
        MediaItem(title: title, mediaClass: "album", contentType: "spotify://album", contentId: albumId(title),
                  canExpand: true, children: tracks(of: albumId(title)).map(track))
    }

    private static func artist(_ name: String) -> MediaItem {
        let albums = Array(Set(catalog.filter { $0.artist == name }.map(\.album))).sorted()
        return MediaItem(title: name, mediaClass: "artist", contentType: "spotify://artist",
                         contentId: "spotify://demo/artist/\(name)", canPlay: false, canExpand: true,
                         children: albums.map(album))
    }

    static let spotify = MediaItem(
        title: "Spotify", mediaClass: "app", contentType: "spotify://library", contentId: "spotify://demo",
        canPlay: false, canExpand: true,
        children: [
            folder("Playlists", "current_user_playlists", playlists.map { playlist($0.title) }),
            folder("Albums", "current_user_saved_albums", albums.map(album)),
            folder("Artists", "current_user_followed_artists", ["The Low Tides", "Juniper Vale", "Ada Reyes"].map(artist)),
            // Liked songs is a list of songs that cannot be played as a whole, as in Home Assistant.
            folder("Liked songs", "current_user_saved_tracks", [4, 9, 13, 0].map(track)),
            folder("Recently played", "current_user_recently_played", [
                playlist("Sunday Kitchen"), album("Slow Water"), playlist("Daily Mix 1"),
            ]),
        ])
}
