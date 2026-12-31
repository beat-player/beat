-- What can be said. A phrase is words, and may have one {slot}: a name out of the library, a number, or {text}, which is
-- whatever was said there.
--
--   any       an artist, album, playlist or track      percent   "fifty", "fifty percent"
--   artist, album, track, playlist                     duration  "thirty seconds", "two minutes"
--   text      anything

---@class beat.voice.Command
---@field id string
---@field phrases string[]
---@field message beat.AnyMessage? # Of another plugin: sent with the slot as `text`
---@field needs string? # Only with this plugin

---@type beat.voice.Command[]
local commands = {
	{ id = "next", phrases = { "next", "next song", "next track", "skip", "skip this", "skip song", "skip track", "skip this song", "skip this track", "play the next song" } },
	{ id = "previous", phrases = { "previous", "previous song", "previous track", "go back", "last song", "go back to the previous track", "go back to the previous song", "play the previous song" } },
	{ id = "restart", phrases = { "start over", "restart", "restart this song", "restart the song", "play this again", "play it again", "from the beginning" } },
	{ id = "pause", phrases = { "pause", "stop", "pause the music", "stop the music", "stop playing", "be quiet", "pause it" } },
	{ id = "resume", phrases = { "play", "resume", "continue", "keep playing", "unpause", "resume the music", "continue playing" } },
	{ id = "skipAlbum", phrases = { "next album", "skip this album", "skip the album", "skip album" } },
	{ id = "skipArtist", phrases = { "next artist", "skip this artist", "skip the artist", "skip artist" } },

	{ id = "play", phrases = {
		"play {any}", "put on {any}", "listen to {any}", "i want to hear {any}", "i want to listen to {any}", "can you play {any}",
		"play some {artist}", "play songs by {artist}", "play music by {artist}", "play something by {artist}", "play the artist {artist}", "play artist {artist}",
		"play the album {album}", "play album {album}", "play the song {track}", "play song {track}", "play the track {track}",
		"play the playlist {playlist}", "play playlist {playlist}", "play my {playlist} playlist", "play my {playlist}"
	} },
	{ id = "shuffle", phrases = {
		"shuffle {any}", "shuffle the album {album}", "shuffle the artist {artist}", "shuffle songs by {artist}", "shuffle the playlist {playlist}",
		"shuffle my {playlist} playlist", "play {any} on shuffle", "play {any} shuffled"
	} },
	{ id = "playNext", phrases = { "play {any} next", "play the song {track} next", "play the album {album} next" } },
	{ id = "queue", phrases = { "queue {any}", "queue up {any}", "add {any} to the queue", "add {any} to queue", "play {any} later", "play {any} after this" } },
	{ id = "show", phrases = { "show {any}", "show me {any}", "open {any}", "go to {any}", "show the album {album}", "open the album {album}", "show the artist {artist}", "open the playlist {playlist}" } },

	{ id = "playAlbum", phrases = { "play this album", "play the whole album", "play the rest of this album", "play the album of this song" } },
	{ id = "playArtist", phrases = { "play this artist", "play more by this artist", "play more from this artist", "play more songs by this artist", "more by this artist" } },
	{ id = "random", phrases = { "play something", "play anything", "play something random", "surprise me", "play a random song", "shuffle everything", "shuffle all", "shuffle my library", "shuffle all songs", "play my music", "play some music", "play music" } },
	{ id = "randomAlbum", phrases = { "play a random album", "play some album", "pick an album" } },
	{ id = "newest", phrases = { "play something new", "play my newest music", "play the newest album", "play what i added last", "play recently added" } },

	{ id = "shuffleOn", phrases = { "shuffle", "turn on shuffle", "shuffle on", "turn shuffle on", "enable shuffle", "shuffle this", "shuffle the queue" } },
	{ id = "shuffleOff", phrases = { "turn off shuffle", "shuffle off", "turn shuffle off", "stop shuffling", "disable shuffle", "play in order" } },
	{ id = "shuffleAlbums", phrases = { "shuffle by album", "shuffle albums", "shuffle by albums", "shuffle the albums", "shuffle my albums" } },
	{ id = "shuffleArtists", phrases = { "shuffle by artist", "shuffle artists", "shuffle by artists" } },
	{ id = "repeatOne", phrases = { "repeat this song", "repeat this track", "repeat this", "repeat one", "loop this song", "loop this", "keep playing this song" } },
	{ id = "repeatAll", phrases = { "repeat", "repeat all", "repeat everything", "repeat the queue", "turn on repeat", "repeat this album", "loop everything" } },
	{ id = "repeatOff", phrases = { "stop repeating", "turn off repeat", "repeat off", "turn repeat off", "stop looping", "dont repeat" } },

	{ id = "volumeUp", phrases = { "louder", "turn it up", "volume up", "turn up the volume", "turn the volume up", "turn it up a bit", "make it louder", "a bit louder" } },
	{ id = "volumeDown", phrases = { "quieter", "softer", "turn it down", "volume down", "turn down the volume", "turn the volume down", "turn it down a bit", "make it quieter", "a bit quieter", "too loud" } },
	{ id = "volume", phrases = { "volume {percent}", "set volume to {percent}", "set the volume to {percent}", "volume to {percent}", "turn it up to {percent}", "turn it down to {percent}", "turn the volume to {percent}" } },
	{ id = "mute", phrases = { "mute", "mute it", "mute the music" } },
	{ id = "unmute", phrases = { "unmute", "unmute it", "sound on" } },
	{ id = "forward", phrases = { "skip forward {duration}", "go forward {duration}", "skip ahead {duration}", "fast forward {duration}", "skip {duration}", "jump ahead {duration}" } },
	{ id = "forwardABit", phrases = { "skip forward", "go forward", "skip ahead", "fast forward" } },
	{ id = "back", phrases = { "go back {duration}", "rewind {duration}", "skip back {duration}", "jump back {duration}" } },
	{ id = "backABit", phrases = { "rewind", "skip back", "go back a bit" } },

	{ id = "sleep", phrases = { "stop in {duration}", "stop playing in {duration}", "stop the music in {duration}", "pause in {duration}", "sleep in {duration}", "set a sleep timer for {duration}", "sleep timer {duration}", "turn off in {duration}" } },
	{ id = "sleepAfter", phrases = { "stop after this song", "stop after this track", "pause after this song", "stop when this song ends" } },
	{ id = "sleepOff", phrases = { "cancel the sleep timer", "cancel sleep timer", "turn off the sleep timer", "stop the sleep timer" } },

	{ id = "nowPlaying", phrases = { "what is this", "whats this", "what song is this", "whats playing", "what is playing", "what song is playing", "whats playing right now", "whats this song", "who is this", "who sings this", "what am i listening to", "what album is this" } },
	{ id = "nextPlaying", phrases = { "whats next", "whats playing next", "what is playing next", "what song is playing next", "what comes next", "whats up next", "whats after this", "what song is next" } },
	{ id = "leftPlaying", phrases = { "how long is this song", "how much is left", "how long is left", "how much longer is this song" } },

	{ id = "addToPlaylist", phrases = { "add this to {playlist}", "add this song to {playlist}", "add this to my {playlist} playlist", "add this song to my {playlist} playlist", "add this to the playlist {playlist}", "put this in {playlist}", "save this to {playlist}" } },
	{ id = "newPlaylist", phrases = { "make a playlist called {text}", "create a playlist called {text}", "new playlist called {text}", "make a new playlist called {text}", "create a new playlist called {text}" } },

	{ id = "goHome", phrases = { "go home", "home", "open home", "show home", "go to the home page" } },
	{ id = "goLibrary", phrases = { "open the library", "show the library", "go to the library", "show my library", "open my library" } },
	{ id = "goPlaylists", phrases = { "show my playlists", "open my playlists", "show playlists", "go to playlists", "open playlists" } },
	{ id = "goSettings", phrases = { "open settings", "show settings", "go to settings", "open the settings" } },
	{ id = "goAlbum", phrases = { "show this album", "open this album", "go to this album", "show the album" } },
	{ id = "goArtist", phrases = { "show this artist", "open this artist", "go to this artist", "show the artist" } },
	{ id = "goQueue", phrases = { "show the queue", "open the queue", "show queue", "open queue" } },
	{ id = "goBack", phrases = { "back", "go to the last page", "close this page" } },
	{ id = "find", phrases = { "search for {text}", "find {text}", "look for {text}", "search {text}", "look up {text}" } },

	{ id = "youtube", needs = "ytdl", phrases = {
		"download {text} from youtube", "download {text}", "get {text} from youtube", "find {text} on youtube", "search youtube for {text}",
		"search for {text} on youtube", "look for {text} on youtube", "download the album {text}", "download the song {text}"
	} },
	{ id = "goDownloads", needs = "ytdl", phrases = { "show downloads", "open downloads", "show my downloads", "how are my downloads" } },

	{ id = "help", phrases = { "help", "what can i say", "what can you do", "what can i do", "show commands" } },
	{ id = "cancel", phrases = { "cancel", "never mind", "nevermind", "forget it", "nothing", "stop listening" } }
}

return commands
