import Foundation
import Testing
@testable import SherwaniManor

private let livingRoom = "media_player.living_room"
private let kitchen = "media_player.kitchen"
private let kitchen2 = "media_player.kitchen_2"
private let bedroom = "media_player.bedroom"

/// A lookup over a few speakers: `(state, group, extra attributes)` by entity id.
private func house(_ speakers: [String: (String, [String]?, [String: Any])]) -> Music.Lookup {
    { id in
        guard let (state, group, extra) = speakers[id] else { return nil }
        var attributes = extra
        if let group { attributes["group_members"] = group }
        return EntityState(entityId: id, state: state, attributes: attributes)
    }
}

@Suite("Music speakers")
struct MusicSpeakerTests {
    @Test func oneRowForEachSpeaker() {
        #expect(Music.speakers == [livingRoom, kitchen, kitchen2, bedroom])
    }

    @Test func aSpeakerIsCalledWhatSonosCallsIt() {
        let state = house([kitchen2: ("idle", nil, ["friendly_name": "Kitchen"]), bedroom: ("idle", nil, ["friendly_name": "Den"])])
        #expect(Music.name(of: kitchen2, state: state) == "Kitchen")
        // A rename in the Sonos app reaches Home Assistant's name, and so the app.
        #expect(Music.name(of: bedroom, state: state) == "Den")
        // Until the speaker is seen, the floor plan's room.
        #expect(Music.name(of: livingRoom, state: state) == "Living Room")
        #expect(Music.name(of: bedroom, state: house([:])) == "Primary Bedroom")
    }

    @Test func theModelComesFromTheDeviceRegistry() {
        #expect(Music.model(of: kitchen2, models: [kitchen2: "Sonos Era 300"]) == "Sonos Era 300")
        // Until the registry answers, what HouseConfig says.
        #expect(Music.model(of: kitchen2, models: [:]) == "Sonos Era 100")
        #expect(Music.model(of: "media_player.elsewhere", models: [:]) == "Speaker")
    }

    @Test func readsTheRegistries() {
        let entries: [String: Any] = [
            kitchen: ["entity_id": kitchen, "device_id": "amp"],
            kitchen2: ["entity_id": kitchen2, "device_id": "era"],
            bedroom: NSNull(),
        ]
        let devices: [[String: Any]] = [
            ["id": "amp", "manufacturer": "Sonos", "model": "Amp", "name": "Kitchen"],
            ["id": "era", "manufacturer": "Sonos", "model": "Era 100", "name": "Kitchen"],
            ["id": "tv", "manufacturer": "Samsung Electronics", "model": "QN65LS03BAFXZA"],
        ]
        #expect(Music.speakerModels(entries: entries, devices: devices) == [kitchen: "Sonos Amp", kitchen2: "Sonos Era 100"])
    }

    @Test func theMakerIsNotSaidTwice() {
        #expect(Music.modelName(manufacturer: "Sonos", model: "Era 100") == "Sonos Era 100")
        #expect(Music.modelName(manufacturer: "Sonos", model: "Sonos Move") == "Sonos Move")
        #expect(Music.modelName(manufacturer: nil, model: "Arc") == "Arc")
        #expect(Music.modelName(manufacturer: "Sonos", model: " ") == nil)
        #expect(Music.shortModel("Sonos Era 100") == "Era 100")
        #expect(Music.shortModel("Arc") == "Arc")
    }

    @Test func twoSpeakersWithOneNameAreToldApartByModel() {
        let state = house([
            livingRoom: ("idle", nil, ["friendly_name": "Living Room"]),
            kitchen: ("idle", nil, ["friendly_name": "Kitchen"]), kitchen2: ("idle", nil, ["friendly_name": "Kitchen"]),
        ])
        #expect(Music.label(of: kitchen, state: state, models: [:]) == "Kitchen (Amp)")
        #expect(Music.label(of: kitchen2, state: state, models: [:]) == "Kitchen (Era 100)")
        #expect(Music.label(of: livingRoom, state: state, models: [:]) == "Living Room")
    }

    @Test func eachSpeakerHasItsOwnVolume() {
        let state = house([kitchen: ("playing", nil, ["volume_level": 0.3]), kitchen2: ("playing", nil, ["volume_level": 0.55])])
        #expect(Music.volume(state(kitchen)) == 30)
        #expect(Music.volume(state(kitchen2)) == 55)
        #expect(Music.volume(EntityState(entityId: kitchen, state: "unavailable", attributes: ["volume_level": 0.3])) == nil)
    }

    @Test func aSpeakerOutsideTheMusicSaysWhatItIsDoing() {
        let state = house([
            livingRoom: ("idle", nil, [:]),
            kitchen: ("unavailable", nil, [:]),
            bedroom: ("playing", nil, ["source": "TV"]),
        ])
        #expect(Music.status(of: livingRoom, state: state) == "Not playing")
        #expect(Music.status(of: kitchen, state: state) == "Offline")
        #expect(Music.status(of: kitchen2, state: state) == "Offline")
        #expect(Music.status(of: bedroom, state: state) == "Playing TV")
    }
}

@Suite("Music groups")
struct MusicGroupTests {
    private let together = house([
        livingRoom: ("playing", [livingRoom, kitchen], [:]),
        kitchen: ("playing", [livingRoom, kitchen], [:]),
        kitchen2: ("idle", [kitchen2], [:]),
        bedroom: ("idle", [bedroom], [:]),
    ])

    @Test func aGroupListsItsLeaderFirst() {
        #expect(Music.group(of: kitchen, state: together) == [livingRoom, kitchen])
        #expect(Music.group(of: bedroom, state: together) == [bedroom])
    }

    @Test func aSpeakerWithNoGroupIsOnItsOwn() {
        #expect(Music.group(of: bedroom, state: house([bedroom: ("idle", nil, [:])])) == [bedroom])
        #expect(Music.group(of: bedroom, state: house([:])) == [bedroom])
    }

    @Test func theScreenFollowsWhateverIsPlaying() {
        // The Kitchen follows the bedroom, which leads.
        let state = house([
            livingRoom: ("idle", [livingRoom], [:]),
            kitchen: ("playing", [bedroom, kitchen], [:]),
            bedroom: ("playing", [bedroom, kitchen], [:]),
        ])
        #expect(Music.coordinator(state: state) == bedroom)
    }

    @Test func itStaysWithTheMusicLastStartedFromTheApp() {
        let state = house([
            livingRoom: ("playing", [livingRoom], [:]),
            kitchen: ("playing", [kitchen, kitchen2], [:]),
            kitchen2: ("playing", [kitchen, kitchen2], [:]),
            bedroom: ("idle", [bedroom], [:]),
        ])
        #expect(Music.coordinator(state: state) == livingRoom)
        #expect(Music.coordinator(preferred: kitchen2, state: state) == kitchen)
        // Once that speaker has nothing, the screen goes back to whatever is playing.
        #expect(Music.coordinator(preferred: bedroom, state: state) == livingRoom)
    }

    @Test func pausedMusicComesBeforeASilentSpeaker() {
        let state = house([livingRoom: ("idle", nil, [:]), bedroom: ("paused", nil, [:])])
        #expect(Music.coordinator(state: state) == bedroom)
    }

    @Test func withNothingPlayingItIsTheFirstSpeakerInReach() {
        let state = house([livingRoom: ("unavailable", nil, [:]), kitchen: ("idle", nil, [:])])
        #expect(Music.coordinator(state: state) == kitchen)
        #expect(Music.coordinator(state: house([:])) == nil)
    }

    @Test func theKitchensSpeakersJoinOneAtATime() {
        // Adding the Era 100 leaves the Kitchen's Amp where it is.
        #expect(Music.change(to: [livingRoom, kitchen, kitchen2], state: together)
            == GroupChange(coordinator: livingRoom, unjoin: [], join: [kitchen2]))
        // Taking the Amp out leaves the Era 100 alone.
        #expect(Music.change(to: [livingRoom], state: together)
            == GroupChange(coordinator: livingRoom, unjoin: [kitchen], join: []))
    }

    @Test func addingASpeakerKeepsTheLeader() {
        #expect(Music.change(to: Music.speakers, state: together)
            == GroupChange(coordinator: livingRoom, unjoin: [], join: [kitchen2, bedroom]))
    }

    @Test func aFollowerLeavesBeforeItLeads() {
        // Only the Kitchen's Amp is wanted, and it follows the Living Room.
        #expect(Music.change(to: [kitchen, kitchen2], state: together)
            == GroupChange(coordinator: kitchen, unjoin: [kitchen], join: [kitchen2]))
    }

    @Test func speakersOutOfReachAreLeftOut() {
        let state = house([livingRoom: ("unavailable", nil, [:]), bedroom: ("idle", nil, [:])])
        #expect(Music.change(to: [livingRoom, bedroom], state: state) == GroupChange(coordinator: bedroom, unjoin: [], join: []))
        #expect(Music.change(to: [livingRoom], state: state) == nil)
    }

    @Test func thePlayButtonNamesTheSpeakers() {
        #expect(Music.playTitle([]) == "Choose a speaker")
        #expect(Music.playTitle(["Kitchen (Era 100)"]) == "Play in Kitchen (Era 100)")
        #expect(Music.playTitle(["Living Room", "Kitchen (Amp)", "Bedroom"]) == "Play on 3 speakers")
    }
}

@Suite("Shuffle and repeat")
struct ShuffleRepeatTests {
    @Test func readsShuffleAndRepeatFromTheSpeaker() {
        let playing = Music.nowPlaying(EntityState(entityId: kitchen, state: "playing", attributes: ["shuffle": true, "repeat": "one"]))
        #expect(playing.shuffle == true)
        #expect(playing.repeatMode == .one)
        let plain = Music.nowPlaying(EntityState(entityId: kitchen, state: "paused", attributes: ["shuffle": false, "repeat": "off"]))
        #expect(plain.shuffle == false)
        #expect(plain.repeatMode == .off)
    }

    @Test func aSpeakerThatDoesNotSayHasNeither() {
        let playing = Music.nowPlaying(EntityState(entityId: kitchen, state: "playing", attributes: ["repeat": "sometimes"]))
        #expect(playing.shuffle == nil)
        #expect(playing.repeatMode == nil)
        #expect(Music.nowPlaying(nil).shuffle == nil)
    }

    @Test func repeatGoesOffAllOneAndRoundAgain() {
        #expect(RepeatMode.off.next == .all)
        #expect(RepeatMode.all.next == .one)
        #expect(RepeatMode.one.next == .off)
        #expect(RepeatMode.allCases.map(\.rawValue) == ["off", "all", "one"])
    }

    @Test func demoSkippingWrapsRoundTheQueue() {
        #expect(DemoMusic.nextPosition(from: 4, count: 5) == 0)
        #expect(DemoMusic.nextPosition(from: 0, count: 5, step: -1) == 4)
        #expect(DemoMusic.nextPosition(from: 2, count: 0) == nil)
    }

    @Test func demoRepeatDecidesWhatFollowsTheEnd() {
        #expect(DemoMusic.nextPosition(from: 2, count: 5, repeatMode: .one, ended: true) == 2)
        #expect(DemoMusic.nextPosition(from: 4, count: 5, repeatMode: .all, ended: true) == 0)
        #expect(DemoMusic.nextPosition(from: 4, count: 5, repeatMode: .off, ended: true) == nil)
        #expect(DemoMusic.nextPosition(from: 1, count: 5, repeatMode: .off, ended: true) == 2)
        // Skipping on by hand moves on even with repeat one.
        #expect(DemoMusic.nextPosition(from: 2, count: 5, repeatMode: .one) == 3)
    }

    @Test func demoShufflePicksAnotherSong() {
        for _ in 0..<20 {
            let next = DemoMusic.nextPosition(from: 1, count: 5, shuffle: true)
            #expect(next != 1 && (0..<5).contains(next ?? -1))
        }
        #expect(DemoMusic.nextPosition(from: 0, count: 1, shuffle: true) == 0)
    }
}

@Suite("Now playing")
struct NowPlayingTests {
    private let at = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func readsTheSongFromTheSpeaker() {
        let state = EntityState(entityId: livingRoom, state: "playing", attributes: [
            "media_title": "Harbor Lights", "media_artist": "The Low Tides", "media_album_name": "Slow Water",
            "media_duration": 220, "media_position": 84,
            "media_position_updated_at": ISO8601DateFormatter.ha.string(from: at),
            "media_content_id": "x-sonos-spotify:spotify%3atrack%3aabc?sid=9", "entity_picture": "/api/media_player_proxy/x?token=t",
        ])
        let playing = Music.nowPlaying(state)
        #expect(playing.title == "Harbor Lights")
        #expect(playing.artist == "The Low Tides")
        #expect(playing.source == "Spotify")
        #expect(playing.isPlaying)
        #expect(playing.duration == 220)
        #expect(playing.picture == "/api/media_player_proxy/x?token=t")
        #expect(!playing.isEmpty)
    }

    @Test func aTelevisionIsItsSource() {
        let playing = Music.nowPlaying(EntityState(entityId: bedroom, state: "playing", attributes: ["source": "TV", "media_title": ""]))
        #expect(playing.title == nil)
        #expect(playing.source == "TV")
        #expect(!playing.isEmpty)
    }

    @Test func aSilentOrMissingSpeakerHasNothing() {
        #expect(Music.nowPlaying(EntityState(entityId: bedroom, state: "idle")).isEmpty)
        #expect(Music.nowPlaying(EntityState(entityId: bedroom, state: "unavailable", attributes: ["media_title": "Old"])).isEmpty)
        #expect(Music.nowPlaying(nil).isEmpty)
    }

    @Test func thePositionMovesOnlyWhilePlaying() {
        var playing = NowPlaying(isPlaying: true, duration: 220, position: 84, positionAt: at)
        #expect(playing.position(at: at.addingTimeInterval(10)) == 94)
        #expect(playing.fraction(at: at.addingTimeInterval(26)) == 0.5)
        playing.isPlaying = false
        #expect(playing.position(at: at.addingTimeInterval(10)) == 84)
    }

    @Test func thePositionStopsAtTheEnd() {
        let playing = NowPlaying(isPlaying: true, duration: 220, position: 200, positionAt: at)
        #expect(playing.position(at: at.addingTimeInterval(60)) == 220)
        #expect(playing.fraction(at: at.addingTimeInterval(60)) == 1)
        #expect(NowPlaying(isPlaying: true).fraction(at: at) == nil)
    }

    @Test("Seconds read as a clock", arguments: [(0.0, "0:00"), (84.0, "1:24"), (136.9, "2:16"), (600.0, "10:00"), (3723.0, "1:02:03"), (-5.0, "0:00")])
    func clock(seconds: Double, text: String) {
        #expect(Music.clock(seconds) == text)
    }
}

@Suite("Media browser")
struct MediaBrowserTests {
    @Test func readsHomeAssistantsReply() throws {
        let reply: [String: Any] = [
            "title": "Sonos", "media_class": "directory", "media_content_type": "root", "media_content_id": NSNull(),
            "can_play": false, "can_expand": true,
            "children": [
                ["title": "Favorites", "media_class": "directory", "media_content_type": "favorites", "media_content_id": "",
                 "can_play": false, "can_expand": true],
                ["title": "Spotify", "media_class": "app", "media_content_type": "spotify://library",
                 "media_content_id": "spotify://abc", "can_play": false, "can_expand": true, "thumbnail": "https://example.com/s.png"],
            ],
        ]
        let top = try #require(MediaItem(json: reply))
        #expect(top.contentId == "")
        #expect(top.children.map(\.title) == ["Favorites", "Spotify"])
        #expect(Music.spotify(in: top.children)?.contentId == "spotify://abc")
        #expect(Music.favorites(in: top.children)?.contentType == "favorites")
        #expect(MediaItem(json: ["media_class": "album"]) == nil)
    }

    /// Home Assistant lists Spotify under the account's name, and a playlist can be both played and opened.
    @Test func spotifyIsFoundUnderTheAccountsName() throws {
        let sources = [
            MediaItem(title: "Camera", mediaClass: "app", contentType: "app", contentId: "media-source://camera",
                      canPlay: false, canExpand: true),
            MediaItem(title: "Sam Example", mediaClass: "app", contentType: "spotify://library",
                      contentId: "spotify://01abc", canPlay: false, canExpand: true),
        ]
        #expect(Music.spotify(in: sources)?.title == "Sam Example")
        let playlist = try #require(MediaItem(json: [
            "title": "Sunday", "media_class": "playlist", "media_content_type": "spotify://playlist",
            "media_content_id": "spotify://01abc/spotify:playlist:xyz", "can_play": true, "can_expand": true,
            "thumbnail": "https://example.com/cover.jpg",
        ]))
        #expect(playlist.canPlay && playlist.kind == "Playlist")
        #expect(playlist.thumbnail == "https://example.com/cover.jpg")
    }

    @Test func withoutSpotifyThereIsNoneToFind() {
        let sources = [MediaItem(title: "Radio Browser", contentType: "app", contentId: "media-source://radio_browser")]
        #expect(Music.spotify(in: sources) == nil)
        #expect(Music.favorites(in: sources) == nil)
    }

    @Test func aPlaylistSaysWhatItIsAndAFolderDoesNot() {
        #expect(MediaItem(title: "Liked Songs", mediaClass: "playlist", contentType: "t", contentId: "i").kind == "Playlist")
        #expect(MediaItem(title: "Playlists", mediaClass: "directory", contentType: "t", contentId: "i").kind == nil)
    }

    @Test func demoModeHasASpotifyLibrary() throws {
        let spotify = try #require(Music.spotify(in: DemoMusic.children(of: nil)))
        let folders = DemoMusic.children(of: spotify)
        #expect(folders.map(\.title) == ["Playlists", "Albums", "Artists", "Liked songs", "Recently played"])
        #expect(folders.allSatisfy { $0.canExpand && !$0.canPlay })
        let playlists = DemoMusic.children(of: folders[0])
        #expect(playlists.first?.title == "Road Trip")
        #expect(playlists.allSatisfy { $0.canPlay && $0.canExpand })
        // An artist opens to their albums.
        let artist = try #require(DemoMusic.children(of: folders[2]).first)
        #expect(!artist.canPlay)
        #expect(DemoMusic.children(of: artist).map(\.title) == ["Slow Water"])
    }

    @Test func demoTracksWrapRoundTheQueue() {
        let playlist = DemoMusic.startingPlaylist
        let count = DemoMusic.tracks(of: playlist).count
        #expect(DemoMusic.media(queue: playlist, position: count)["media_title"] as? String
            == DemoMusic.media(queue: playlist)["media_title"] as? String)
        let last = DemoMusic.media(queue: playlist, position: -1)
        #expect(last["queue_position"] as? Int == count)
        #expect(DemoMusic.place(last)?.position == count - 1)
        #expect(DemoMusic.place(last)?.queue == playlist)
        #expect(Music.source(DemoMusic.media(queue: playlist)) == "Spotify")
    }
}

@Suite("Track lists")
struct TrackListTests {
    private let playlist = MediaItem(title: "Sunday", mediaClass: "playlist", contentType: "spotify://playlist",
                                     contentId: "spotify://01abc/spotify:playlist:xyz", canPlay: true, canExpand: true)
    private let song = MediaItem(title: "Riptide", mediaClass: "track", contentType: "spotify://track",
                                 contentId: "spotify://01abc/spotify:track:7yq")

    /// What Home Assistant 2026.12.1 gave for a playlist through a speaker's media browser.
    @Test func aPlaylistOpensToItsSongs() throws {
        let reply: [String: Any] = [
            "title": "Sunday", "media_class": "playlist", "children_media_class": "track",
            "media_content_type": "spotify://playlist", "media_content_id": "spotify://01abc/spotify:playlist:xyz",
            "can_play": true, "can_expand": true, "can_search": false,
            "children": [
                ["title": "My Girl", "media_class": "track", "media_content_type": "spotify://track",
                 "media_content_id": "spotify://01abc/spotify:track:6jW", "can_play": true, "can_expand": false,
                 "can_search": false, "thumbnail": "https://example.com/a.jpg"],
                ["title": "Riptide", "media_class": "track", "media_content_type": "spotify://track",
                 "media_content_id": "spotify://01abc/spotify:track:7yq", "can_play": true, "can_expand": false,
                 "can_search": false],
            ],
        ]
        let opened = try #require(MediaItem(json: reply))
        #expect(opened.children.map(\.title) == ["My Girl", "Riptide"])
        #expect(opened.children.allSatisfy { $0.canPlay && !$0.canExpand })
        // A song does not say "Track" under its name.
        #expect(opened.children[0].kind == nil)
    }

    @Test func aSongPlaysItsPlaylistFromThatSong() {
        let pick = Music.pick(song, at: 3, in: playlist)
        #expect(pick.container == playlist)
        #expect(pick.position == 3)
        #expect(pick.picks(song, in: playlist))
        #expect(!pick.picks(song, in: nil))
    }

    @Test func aSongInAListThatCannotPlayPlaysAlone() {
        let liked = MediaItem(title: "Liked songs", mediaClass: "directory", contentType: "spotify://current_user_saved_tracks",
                              contentId: "spotify://01abc/current_user_saved_tracks", canPlay: false, canExpand: true)
        #expect(Music.pick(song, at: 3, in: liked) == MusicPick(item: song))
        #expect(Music.pick(song, at: 0, in: nil) == MusicPick(item: song))
    }

    @Test func playAllIsThePlaylistOnItsOwn() {
        let pick = MusicPick(item: playlist)
        #expect(pick.picks(playlist, in: nil))
        #expect(pick.position == 0)
    }

    @Test func theRightSongIsPlayingWhateverItsCase() {
        let state = EntityState(entityId: kitchen, state: "playing", attributes: ["media_title": "Café Del Mar"])
        #expect(Music.isPlaying(title: "cafe del mar", on: state))
        #expect(!Music.isPlaying(title: "Riptide", on: state))
        #expect(!Music.isPlaying(title: "Riptide", on: nil))
    }

    @Test func demoPlaylistsAndAlbumsOpenToTheirSongs() throws {
        let spotify = try #require(Music.spotify(in: DemoMusic.children(of: nil)))
        let folders = DemoMusic.children(of: spotify)
        let playlist = try #require(DemoMusic.children(of: folders[0]).first { $0.title == "Sunday Kitchen" })
        let songs = DemoMusic.children(of: playlist)
        #expect(songs.map(\.title) == DemoMusic.tracks(of: playlist.contentId).map { DemoMusic.catalog[$0].title })
        #expect(songs.allSatisfy { $0.canPlay && !$0.canExpand && $0.mediaClass == "track" })
        let album = try #require(DemoMusic.children(of: folders[1]).first { $0.title == "Maps" })
        #expect(DemoMusic.children(of: album).map(\.title) == ["Northbound", "Compass Rose", "Paper Mountains"])
        // Liked songs are songs, with no list to play whole.
        #expect(DemoMusic.children(of: folders[3]).allSatisfy { $0.mediaClass == "track" })
    }

    @Test func demoPlaysAPlaylistFromTheChosenSong() throws {
        let playlist = DemoMusic.startingPlaylist
        let third = DemoMusic.tracks(of: playlist)[2]
        let media = DemoMusic.media(queue: playlist, position: 2)
        #expect(media["media_title"] as? String == DemoMusic.catalog[third].title)
        #expect(media["queue_position"] as? Int == 3)
        // A song on its own is a queue of one.
        #expect(DemoMusic.tracks(of: DemoMusic.trackId(5)) == [5])
        #expect(DemoMusic.tracks(of: "spotify://demo/track/99").count == DemoMusic.catalog.count)
    }
}
