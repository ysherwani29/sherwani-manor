import Foundation
import Testing
@testable import SherwaniManor

@Suite("Spotify sign-in")
struct SpotifySignInTests {
    /// RFC 7636, appendix B.
    @Test func theChallengeIsTheVerifiersHash() {
        #expect(SpotifyAuth.challenge(for: "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk")
            == "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM")
    }

    @Test func aVerifierIsLongAndURLSafe() {
        let verifier = SpotifyAuth.makeVerifier()
        #expect((43...128).contains(verifier.count))
        #expect(verifier.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" })
        #expect(verifier != SpotifyAuth.makeVerifier())
    }

    @Test func theSignInPageAsksForACodeWithNoScopes() throws {
        let url = try #require(SpotifyAuth.authorizeURL(clientId: "abc", challenge: "xyz", state: "s1"))
        let items = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
        func value(_ name: String) -> String? { items.first { $0.name == name }?.value }
        #expect(url.host() == "accounts.spotify.com")
        #expect(value("client_id") == "abc")
        #expect(value("response_type") == "code")
        #expect(value("redirect_uri") == "sherwanimanor://spotify-callback")
        #expect(value("code_challenge_method") == "S256")
        #expect(value("code_challenge") == "xyz")
        #expect(value("state") == "s1")
        #expect(value("scope") == nil)
    }

    @Test func theCodeComesBackWithTheSameState() throws {
        let back = try #require(URL(string: "sherwanimanor://spotify-callback?code=c0de&state=s1"))
        #expect(try SpotifyAuth.code(from: back, state: "s1") == "c0de")
        #expect(throws: SpotifyError.self) { try SpotifyAuth.code(from: back, state: "other") }
        let refused = try #require(URL(string: "sherwanimanor://spotify-callback?error=access_denied&state=s1"))
        #expect(throws: SpotifyError.cancelled) { try SpotifyAuth.code(from: refused, state: "s1") }
    }

    @Test func theFormIsEncoded() {
        let body = String(decoding: SpotifyAuth.form(["redirect_uri": "sherwanimanor://spotify-callback", "code": "a b+c"]), as: UTF8.self)
        #expect(body == "code=a%20b%2Bc&redirect_uri=sherwanimanor%3A%2F%2Fspotify-callback")
    }

    @Test func aTokenLastsAsLongAsSpotifySays() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let token = try #require(SpotifyToken(json: ["access_token": "a", "refresh_token": "r", "expires_in": 3600], now: now))
        #expect(token.expires == now.addingTimeInterval(3600))
        #expect(token.isFresh(at: now.addingTimeInterval(3000)))
        // A minute before the end it counts as run out, so a search never carries a dying token.
        #expect(!token.isFresh(at: now.addingTimeInterval(3550)))
    }

    @Test func aRefreshKeepsTheRefreshTokenUnlessANewOneComes() throws {
        let kept = try #require(SpotifyToken(json: ["access_token": "a2", "expires_in": 3600], previousRefresh: "r1"))
        #expect(kept.refresh == "r1")
        let rotated = try #require(SpotifyToken(json: ["access_token": "a2", "refresh_token": "r2"], previousRefresh: "r1"))
        #expect(rotated.refresh == "r2")
        #expect(SpotifyToken(json: ["access_token": "a"]) == nil)
    }
}

@Suite("Spotify search")
struct SpotifySearchTests {
    private let library = "spotify://01ABC"

    @Test func searchesSongsArtistsAlbumsAndPlaylistsTenEach() throws {
        let url = try #require(SpotifySearch.url(for: "noah kahan"))
        let items = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
        #expect(url.absoluteString.hasPrefix("https://api.spotify.com/v1/search?"))
        #expect(items.first { $0.name == "q" }?.value == "noah kahan")
        #expect(items.first { $0.name == "type" }?.value == "track,artist,album,playlist")
        #expect(items.first { $0.name == "limit" }?.value == "10")
    }

    /// The shape of Spotify's reply, cut down.
    private let reply: [String: Any] = [
        "tracks": ["items": [[
            "name": "Orbiter", "uri": "spotify:track:4W6", "duration_ms": 286_000,
            "artists": [["name": "Noah Kahan"], ["name": "Someone"]],
            "album": ["images": [
                ["url": "https://i.scdn.co/640", "width": 640], ["url": "https://i.scdn.co/300", "width": 300],
                ["url": "https://i.scdn.co/64", "width": 64],
            ]],
        ]]],
        "artists": ["items": [[
            "name": "Noah Kahan", "uri": "spotify:artist:2RQ", "images": [["url": "https://i.scdn.co/n", "width": 320]],
        ]]],
        "albums": ["items": [[
            "name": "The Great Divide", "uri": "spotify:album:9xx", "artists": [["name": "Noah Kahan"]],
            "images": [["url": "https://i.scdn.co/a", "width": 300]],
        ]]],
        "playlists": ["items": [
            NSNull(),
            ["name": "This Is Noah Kahan", "uri": "spotify:playlist:37i", "owner": ["display_name": "Spotify"], "images": []],
        ]],
    ]

    @Test func readsWhatSpotifyFound() {
        let found = SpotifySearch.results(json: reply, library: library)
        #expect(found.songs.map(\.title) == ["Orbiter"])
        #expect(found.songs[0].subtitle == "Noah Kahan, Someone")
        #expect(found.songs[0].thumbnail == "https://i.scdn.co/300")
        #expect(found.albums[0].subtitle == "Album · Noah Kahan")
        // Spotify can put null in place of a playlist.
        #expect(found.playlists.map(\.title) == ["This Is Noah Kahan"])
        #expect(found.playlists[0].subtitle == "Playlist · Spotify")
        #expect(found.playlists[0].thumbnail == nil)
        #expect(!found.isEmpty)
        #expect(SpotifySearch.results(json: [:], library: library).isEmpty)
    }

    @Test func whatIsFoundIsNamedAsHomeAssistantsBrowserNamesIt() {
        let found = SpotifySearch.results(json: reply, library: library)
        let song = found.songs[0]
        #expect(song.contentType == "spotify://track")
        #expect(song.contentId == "spotify://01ABC/spotify:track:4W6")
        #expect(song.canPlay && !song.canExpand)
        let album = found.albums[0]
        #expect(album.contentType == "spotify://album")
        #expect(album.contentId == "spotify://01ABC/spotify:album:9xx")
        // An album or playlist found opens through Home Assistant to its songs.
        #expect(album.canPlay && album.canExpand)
        #expect(album.kind == "Album")
    }

    @Test func withoutSpotifyInHomeAssistantItPlaysTheSpotifyLink() {
        let found = SpotifySearch.results(json: reply, library: nil)
        #expect(found.albums[0].contentType == "music")
        #expect(found.albums[0].contentId == "spotify:album:9xx")
        #expect(!found.albums[0].canExpand)
    }

    @Test func anArtistFoundOpensButDoesNotPlay() throws {
        let artist = try #require(SpotifySearch.results(json: reply, library: library).artists.first)
        #expect(artist.title == "Noah Kahan")
        #expect(artist.subtitle == "Artist")
        #expect(artist.contentType == "spotify://artist")
        #expect(artist.contentId == "spotify://01ABC/spotify:artist:2RQ")
        #expect(!artist.canPlay && artist.canExpand)
        // The app opens it through Spotify, so it opens even without Spotify in Home Assistant.
        let bare = try #require(SpotifySearch.results(json: reply, library: nil).artists.first)
        #expect(bare.contentType == "spotify://artist" && bare.canExpand)
    }

    @Test func choosesAPictureBigEnoughForARow() {
        #expect(SpotifySearch.thumbnail([["url": "s", "width": 64], ["url": "m", "width": 300], ["url": "l", "width": 640]]) == "m")
        #expect(SpotifySearch.thumbnail([["url": "s", "width": 64], ["url": "t", "width": 32]]) == "s")
        #expect(SpotifySearch.thumbnail([]) == nil)
        #expect(SpotifySearch.thumbnail(nil) == nil)
    }

    @Test func aSongFoundPlaysOnItsOwn() {
        let song = SpotifySearch.results(json: reply, library: library).songs[0]
        #expect(Music.pick(song, at: 0, in: nil) == MusicPick(item: song))
    }

    @Test func demoModeSearchesArtists() {
        #expect(DemoMusic.search("ada").artists.map(\.title) == ["Ada Reyes"])
        #expect(DemoMusic.search("ada").artists.first?.canExpand == true)
    }

    @Test func demoModeSearchesItsLibrary() throws {
        let found = DemoMusic.search("kitchen")
        #expect(found.playlists.map(\.title) == ["Sunday Kitchen"])
        let byArtist = DemoMusic.search("ada reyes")
        #expect(byArtist.songs.map(\.title) == ["Northbound", "Compass Rose", "Paper Mountains"])
        #expect(byArtist.songs.allSatisfy { $0.subtitle == "Ada Reyes" })
        #expect(byArtist.albums.map(\.title) == ["Maps"])
        // An album found opens to its songs, as in the library.
        let album = try #require(byArtist.albums.first)
        #expect(DemoMusic.children(of: album).count == 3)
        #expect(DemoMusic.search("  ").isEmpty)
        #expect(DemoMusic.search("zzz").isEmpty)
    }
}

@Suite("Spotify artists")
struct SpotifyArtistTests {
    private let library = "spotify://01ABC"

    @Test func readsTheArtistFromItsAddress() {
        #expect(SpotifySearch.artistId("spotify://01m9/spotify:artist:6vBk5my5I6oyRJB4Z6kc41") == "6vBk5my5I6oyRJB4Z6kc41")
        #expect(SpotifySearch.artistId("spotify:artist:6vBk") == "6vBk")
        #expect(SpotifySearch.artistId("spotify://01m9/spotify:album:9xx") == nil)
        #expect(SpotifySearch.artistId("spotify://01m9/spotify:artist:") == nil)
    }

    @Test func asksForAlbumsAndSinglesAndSearchesForSongs() throws {
        let albums = try #require(SpotifySearch.artistAlbumsURL("6vBk"))
        let albumItems = try #require(URLComponents(url: albums, resolvingAgainstBaseURL: false)?.queryItems)
        #expect(albums.path() == "/v1/artists/6vBk/albums")
        #expect(albumItems.first { $0.name == "include_groups" }?.value == "album,single")
        #expect(albumItems.first { $0.name == "limit" }?.value == "10")
        let songs = try #require(SpotifySearch.artistSongsURL("Robin / Cat Stevens"))
        let songItems = try #require(URLComponents(url: songs, resolvingAgainstBaseURL: false)?.queryItems)
        #expect(songItems.first { $0.name == "q" }?.value == "Robin / Cat Stevens")
        #expect(songItems.first { $0.name == "type" }?.value == "track")
    }

    @Test func thePageKeepsOnlyTheArtistsSongs() {
        let songs: [String: Any] = ["tracks": ["items": [
            ["name": "Wild World", "uri": "spotify:track:1", "artists": [["id": "cat", "name": "Robin / Cat Stevens"]]],
            ["name": "Wild World (cover)", "uri": "spotify:track:2", "artists": [["id": "other", "name": "Someone"]]],
            NSNull(),
            ["name": "Father and Son", "uri": "spotify:track:3",
             "artists": [["id": "x", "name": "Guest"], ["id": "cat", "name": "Robin / Cat Stevens"]]],
        ]]]
        let albums: [String: Any] = ["items": [
            ["name": "Tea for the Tillerman", "uri": "spotify:album:t", "album_type": "album", "release_date": "1970-11-23"],
            ["name": "Peace Train (Live)", "uri": "spotify:album:p", "album_type": "single", "release_date": "2021"],
        ]]
        let page = SpotifySearch.artist(id: "cat", albums: albums, songs: songs, library: library)
        #expect(page.songs.map(\.title) == ["Wild World", "Father and Son"])
        #expect(page.songs.allSatisfy { $0.canPlay && !$0.canExpand })
        #expect(page.albums.map(\.subtitle) == ["Album · 1970", "Single · 2021"])
        #expect(page.albums[0].contentId == "spotify://01ABC/spotify:album:t")
        #expect(page.albums[0].canExpand)
        #expect(page.artists.isEmpty && page.playlists.isEmpty)
    }

    @Test func aSongOnAnArtistsPagePlaysOnItsOwn() throws {
        let artist = MediaItem(title: "Ada Reyes", mediaClass: "artist", contentType: "spotify://artist",
                               contentId: "spotify://demo/artist/Ada Reyes", canPlay: false, canExpand: true)
        let song = try #require(DemoMusic.artistPage("Ada Reyes").songs.first)
        #expect(Music.pick(song, at: 0, in: artist) == MusicPick(item: song))
    }

    @Test func demoModesArtistPage() {
        let page = DemoMusic.artistPage("Ada Reyes")
        #expect(page.songs.map(\.title) == ["Northbound", "Compass Rose", "Paper Mountains"])
        #expect(page.songs.first?.subtitle == "Maps")
        #expect(page.albums.map(\.title) == ["Maps"])
        #expect(DemoMusic.artistPage("Nobody").isEmpty)
    }
}
