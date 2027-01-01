import Foundation

/// What a Spotify search found, as media browser items, so they open and play the way the
/// Choose music screen's lists do.
struct SpotifyResults: Equatable {
    var songs: [MediaItem] = []
    var artists: [MediaItem] = []
    var albums: [MediaItem] = []
    var playlists: [MediaItem] = []

    var isEmpty: Bool { songs.isEmpty && artists.isEmpty && albums.isEmpty && playlists.isEmpty }
}

/// Reading Spotify's search and artists, the things the app asks Spotify itself: Home Assistant
/// cannot search Spotify, and since February 2026 it cannot open a Spotify artist either (it asks
/// for the artist's top songs, which Spotify no longer gives). What is found plays through Home
/// Assistant like anything else.
enum SpotifySearch {
    /// The most Spotify gives of each kind since February 2026.
    static let limit = 10

    /// Songs, artists, albums and playlists for `query`.
    static func url(for query: String, types: String = "track,artist,album,playlist") -> URL? {
        var parts = URLComponents(string: "https://api.spotify.com/v1/search")
        parts?.queryItems = [
            URLQueryItem(name: "q", value: query),
            URLQueryItem(name: "type", value: types),
            URLQueryItem(name: "limit", value: String(limit)),
        ]
        return parts?.url
    }

    // MARK: Artists

    /// The Spotify id in an artist's address ("spotify://<entry>/spotify:artist:6vBk…" or
    /// "spotify:artist:6vBk…"), when it is a Spotify artist.
    static func artistId(_ contentId: String) -> String? {
        guard let range = contentId.range(of: "spotify:artist:") else { return nil }
        let id = String(contentId[range.upperBound...])
        return id.isEmpty || id.contains("/") ? nil : id
    }

    /// An artist's albums and singles, newest first, ten of them.
    static func artistAlbumsURL(_ id: String) -> URL? {
        var parts = URLComponents(string: "https://api.spotify.com/v1/artists/\(id)/albums")
        parts?.queryItems = [
            URLQueryItem(name: "include_groups", value: "album,single"),
            URLQueryItem(name: "limit", value: String(limit)),
        ]
        return parts?.url
    }

    /// Songs for an artist's page. Spotify no longer gives an artist's top songs, so this searches
    /// for the name, and `artist(albums:songs:…)` keeps the songs that are theirs.
    static func artistSongsURL(_ name: String) -> URL? { url(for: name, types: "track") }

    /// An artist's page: their songs from a search for their name, then their albums.
    static func artist(id: String, albums albumsJSON: [String: Any], songs songsJSON: [String: Any],
                       library: String?) -> SpotifyResults {
        let tracks = objects((songsJSON["tracks"] as? [String: Any])?["items"]).filter { track in
            (track["artists"] as? [[String: Any]] ?? []).contains { $0["id"] as? String == id }
        }
        let albums = objects(albumsJSON["items"]).compactMap { album -> MediaItem? in
            let kind = (album["album_type"] as? String)?.lowercased() == "single" ? "Single" : "Album"
            let year = (album["release_date"] as? String).map { String($0.prefix(4)) }
            return item(album, kind: "album", subtitle: [kind, year].compactMap { $0 }.joined(separator: " · "),
                        images: album["images"], library: library)
        }
        return SpotifyResults(songs: songs(tracks, library: library), albums: albums)
    }

    // MARK: Search

    /// Reads Spotify's reply. `library` is Spotify's place in Home Assistant's media browser
    /// ("spotify://<entry>"): with it, an album or playlist found opens through Home Assistant to its
    /// songs. Without it, each can only be played whole.
    static func results(json: [String: Any], library: String?) -> SpotifyResults {
        func items(_ kind: String) -> [[String: Any]] { objects((json[kind] as? [String: Any])?["items"]) }
        let found = items("artists").compactMap { artist in
            item(artist, kind: "artist", subtitle: "Artist", images: artist["images"], library: library)
        }
        let albums = items("albums").compactMap { album in
            item(album, kind: "album", subtitle: ["Album", artists(album)].compactMap { $0 }.joined(separator: " · "),
                 images: album["images"], library: library)
        }
        let playlists = items("playlists").compactMap { playlist -> MediaItem? in
            let owner = (playlist["owner"] as? [String: Any])?["display_name"] as? String
            return item(playlist, kind: "playlist", subtitle: ["Playlist", owner].compactMap { $0 }.joined(separator: " · "),
                        images: playlist["images"], library: library)
        }
        return SpotifyResults(songs: songs(items("tracks"), library: library), artists: found, albums: albums,
                              playlists: playlists)
    }

    /// Spotify's objects in a list. Spotify can put null in place of one it will not show.
    private static func objects(_ list: Any?) -> [[String: Any]] {
        (list as? [Any] ?? []).compactMap { $0 as? [String: Any] }
    }

    private static func songs(_ tracks: [[String: Any]], library: String?) -> [MediaItem] {
        tracks.compactMap { track in
            let album = track["album"] as? [String: Any]
            return item(track, kind: "track", subtitle: artists(track), images: album?["images"], library: library)
        }
    }

    /// "Drake, Rihanna".
    private static func artists(_ json: [String: Any]) -> String? {
        let names = (json["artists"] as? [[String: Any]] ?? []).compactMap { $0["name"] as? String }
        return names.isEmpty ? nil : names.joined(separator: ", ")
    }

    private static func item(_ json: [String: Any], kind: String, subtitle: String?, images: Any?,
                             library: String?) -> MediaItem? {
        guard let title = json["name"] as? String, let uri = json["uri"] as? String, uri.hasPrefix("spotify:") else {
            return nil
        }
        let (contentType, contentId) = address(uri, kind: kind, library: library)
        // An artist cannot be played, only opened, and the app opens it through Spotify itself.
        let isArtist = kind == "artist"
        return MediaItem(title: title, mediaClass: kind, contentType: contentType, contentId: contentId,
                         canPlay: !isArtist, canExpand: isArtist || (kind != "track" && library != nil),
                         thumbnail: thumbnail(images), subtitle: subtitle)
    }

    /// How Home Assistant names a Spotify item: as its media browser does
    /// ("spotify://track", "spotify://<entry>/spotify:track:…") when Spotify is connected there,
    /// else the bare address, which Sonos plays as a Spotify link.
    static func address(_ uri: String, kind: String, library: String?) -> (type: String, id: String) {
        guard let library, !library.isEmpty else { return (kind == "artist" ? "spotify://artist" : "music", uri) }
        return ("spotify://\(kind)", library + "/" + uri)
    }

    /// The smallest picture at least 160 pixels wide, else the largest.
    static func thumbnail(_ images: Any?) -> String? {
        let list = (images as? [[String: Any]] ?? []).compactMap { image -> (url: String, width: Int)? in
            guard let url = image["url"] as? String else { return nil }
            return (url, (image["width"] as? NSNumber)?.intValue ?? 0)
        }
        let bigEnough = list.filter { $0.width >= 160 }.min { $0.width < $1.width }
        return (bigEnough ?? list.max { $0.width < $1.width })?.url
    }
}
