# Synxed Radio for Godot

The Synxed in-game radio as a Godot add-on: music stations, playlists and DJ mixes, the
player drawn as the Synxed design draws it, likes, and ads.

## Install

In a terminal, in your project's folder, get the add-on at its release tag and copy it in:

```bash
git clone --depth 1 --branch v0.5.2 https://github.com/synxed-dev/godot-sdk.git ../godot-sdk
mkdir -p addons && cp -R ../godot-sdk/addons/synxed addons/
```

Then enable **Synxed Radio** under Project Settings → Plugins. That adds the `Synxed` autoload. The bundled
Opus decoder (`addons/synxed/native/`) comes with it, for macOS, Windows, Linux, Android and iOS.

The developer guides are at https://docs.synxed.com. For anything else, write to support@synxed.com.

The add-on's version is `version` in `addons/synxed/plugin.cfg`. A game may read it (for a build
label, say); keep that file in exports with an include filter, `addons/synxed/plugin.cfg`.

A Godot web export has no radio. The decoder is a native extension, and a web export can't load
one, so a Godot game on the web plays no music and shows no player.

## Start the radio

```gdscript
Synxed.start(game_key)
```

The player draws itself in the corner the game's look gives, and nothing is drawn until the first
song is ready. To place it yourself, add `addons/synxed/player.tscn` to your scene and set its
**Corner**; a corner set there wins over the look's. A game can place the player, but not restyle
it: its colours and avatar come from the game's look on the server. The look's stations view (`wheel` or
`dashboard`) changes nothing from 0.5.0 on: the ring opens either way.

**Size.** The player follows your game's own UI scale: the root window's `content_scale_factor` (a
settings slider, say) grows it. It's held in only where it wouldn't fit: smaller where the screen is too
narrow for it, and where an open part of it would be taller than the screen. A game that sets no
UI scale draws it as before.

## Which call is for what

| Call | Use it for |
|---|---|
| `Synxed.lower()` / `Synxed.restore()` | Dialogue, and the game's pause screen. The music carries on quietly. |
| `Synxed.pause()` / `Synxed.resume()` | A cutscene, or anything else with sound of its own. `resume()` also starts a radio the session says starts quiet. While the game's `pause()` is in force the player's button shows play, and a press on it only clears the player's own pause, so the music starts the moment the game calls `resume()`. |
| `Synxed.muted` | The game's own mute switch, settable. Remembered between runs. |
| `Synxed.report_input()` | Tells the radio the player is active, so it doesn't stop as idle. The add-on also sees the game's own input events. |
| `Synxed.stop()` | Stops the radio and hides the player. |
| `Synxed.is_player_open` | Read-only: true while the radio ring, "About this ad" or the Hub code screen is open over the game. |
| `Synxed.set_privacy(signals)` | The player's privacy choices from your consent tool, for the radio's ad requests. See "Partner ads and privacy". |
| `Synxed.erase_local_data()` | A "reset" or "delete my data" in your game: stops the radio and erases everything it keeps on the device. See "What stays on the device, and erasing it". |

Signals: `ready` (Node's own signal, emitted again once the radio has connected and knows its
stations), `song_changed(song)` with `title`, `artist`, `station` and `sponsor`,
`state_changed(state)` with a `Synxed.RadioState`, and `error(code)`.

`error(code)` carries the same codes, at the same moments, as the other Synxed players. The radio
handles each one itself; the signal is for the game's logs.

| Code | When |
|---|---|
| `invalid_key` | `start()` was given no key, or one too short to be a key. Nothing is sent. |
| The API's own code | The radio service refused the key or the request. The state then turns `OFF`, and the radio doesn't ask again this run. |
| `player_too_old` | The radio service refused this add-on's version as older than it takes (426), on a session start or on a renewal. As for a refused key: any music stops, the state turns `OFF`, and nothing more is asked until the game calls `stop()` and `start()`; `start()` with the same key on a radio that is off does nothing. Update the add-on. |
| The reason the radio is off | The game's radio is switched off. The state then turns `OFF`, and the radio asks again every few minutes. |
| `network` | The radio service didn't answer. Once, until a session starts. |
| `bad_response` | The radio service's answer couldn't be read. Once, until a session starts. |
| The API's code, or `http_<status>` | The radio service answered with another error. Once, until a session starts. |
| `audio_unavailable` | A song's audio couldn't be fetched or played. The radio moves on to the next song. |
| `internal` | A script error inside the add-on. Once a start. The radio hears it too, as an `error` event with the code alone. Godot reports script errors only in a debug build (a debug export, or a run without the editor's debugger), so a release export never sends it. |

There is no call to skip, go back, seek or choose a song: the server decides what plays. The
player's own skip button goes forward, within the session's hourly limit.

The radio plays on its own audio bus, `Synxed` (made, sending to `Master`, when the game has no bus
of that name), so a game can route and mix it. Muting the game's `Master` bus, or the `Synxed` bus,
pauses the radio where it is. While the ring is open there is a second bus, `SynxedRing`, for its sounds: it
follows the `Synxed` bus's volume, mute and send, and goes when the ring closes.

## Other apps' music

On a phone the radio replaces music another app is playing, as the other Synxed players do:

- **Android:** when the radio starts to play it takes the device's audio focus, so the other app's
  music stops. Another app taking the sound for a while (a call) pauses the radio until it ends;
  one asking to duck lowers it. One that takes the sound for good (the player starts their own
  music) pauses it, with the play button showing, until the player presses play or the game calls
  `resume()`. A radio that starts quiet, or has nothing it may play yet, leaves other music alone
  until it plays. This uses Godot's own Java bridge: no Android plugin and no Gradle build are
  needed.
- **iOS:** the audio session decides, and Godot sets it once, as the game opens. The add-on sets the
  project's `audio/general/ios/session_category` to **Playback** (with `mix_with_others` off), as a
  music app does, if the project still has Godot's default, Ambient. So on iOS another app's music
  stops when the game opens, not when the radio starts, even in a game whose radio starts quiet, and
  the radio (with the game's own sound) plays through the silent switch. It does this once, when you
  enable the add-on or first open the project with this version, and records it as
  `synxed/ios/session_category_set`. A category you chose yourself is kept, then and afterwards,
  Solo Ambient included, and an iOS export warns if it mixes with other apps' music. So is a project
  that turned `mix_with_others` on: it keeps the player's own music playing, and the add-on leaves
  both settings as they are. A project that enabled the add-on by editing `project.godot` should set
  the category itself.
- **Windows, macOS and Linux:** these systems give one app no way to stop another's music, so both
  play.

## A song cut off on a phone

A phone may end a game while it is in the background. So on Android and iOS, when the game goes to
the background, the add-on saves the song playing and how much of it was heard, and the next start of
the game sends it as stopped. Coming back to the game clears it; the song then carries on as usual.
An ad playing then is saved the same way and sent as failed. It still counts as its slot's ad: after
the relaunch, two songs are heard before the next ad.

## Partner ads and privacy

Besides Synxed's own ads, the radio can fill an ad slot from an ad partner (turms): the radio service asks
the partner for an audio ad, and the add-on plays it like any other ad. The add-on
does so from version 0.2.0 on: the radio offers a partner's ads only to that version and later, because the
partner counts its ads from the listener's device.

A partner's ad audio may be MP3. The add-on plays an MP3 ad with Godot's own MP3 decoder, in memory (it
is never stored); music and Synxed's own ads stay Opus. An ad in a format Godot can't decode (AAC) is
passed over before it starts, and the music carries on. So is a partner's ad that runs more than 5 s
longer than it says (or over 120 s when it says nothing); one whose length only shows as it plays stops
there.

An ad's audio is fetched only from a public address: its host is looked up first, and refused if it isn't public.
The add-on then connects to the very address it checked.

What passes to whom:

- **To the partner, from the device:** as a partner's ad plays, the add-on calls the tracking addresses it
  came with (when its sound starts, at each quarter heard, at its end, when "Shop now" opens it, and when it
  fails). Each is one plain GET carrying only the device's user agent: no install ID, no token, nothing else
  of the add-on's. Only what was heard is called; nothing is retried.
- **To the radio service, with each ad request:** the device's user agent
  (`SynxedRadio-Godot/<version> (<OS name>)`), its language (the locale as a BCP 47 tag, `en-GB`), and the
  privacy signals the game gave with `set_privacy`. The radio service passes them on to the partner for
  that one request, where the signals allow it, and keeps none of them.
  For that request the radio service also gives the partner the device's network address, the country, and
  an ID for the install and one for the session, made from ours: they can't be turned back into ours, but
  the install's stays the same each time.

Godot has no consent storage the add-on could read on every platform, and the add-on never reads the
device's ad ID (IDFA or GAID) itself. So the privacy signals are only ever what your game gives:

```gdscript
Synxed.set_privacy({
    "gdpr_applies": 1,              # 0 or 1, from your consent tool
    "tc_string": tcf_string,        # the TCF v2 consent string
    "gpp_string": gpp_string,       # the GPP string, and its section IDs
    "gpp_sid": "2",
    "us_privacy": "1YNN",           # the IAB US privacy string
    "ad_id": ad_id,                 # only if your game reads it and may pass it on
    "ad_id_kind": "gaid",           # "idfa" or "gaid"
    "limit_ad_tracking": false,     # true when the device limits ad tracking
})
Synxed.set_privacy(null)            # clears them (the ad request then says only limit_ad_tracking: true)
```

Leave out what you don't have. Values of the wrong type or length are left out. An ad ID never goes
when `limit_ad_tracking` is true. It is also left out, and the other values still go, when:

- GDPR applies, and the TC string is missing, can't be read, or doesn't give consent for all of Purposes 1 (storing and
  reading information on the device), 3 (a personalised ads profile) and 4 (choosing personalised ads). GDPR counts as
  applying unless the values say it doesn't, and always where the radio says it does: in the EEA, the UK, Switzerland and
  the EU's outermost regions, or when it can't tell the player's country;
- the US privacy string opts the player out of sale, or can't be read;
- the GPP section IDs name a US section (6 and up) or can't be read, with or without a GPP string, or a GPP string comes
  without them. The SDK doesn't read what a GPP section says, so it holds the ID back rather than guess.

The ad request says
`limit_ad_tracking: true` whenever no ad ID goes (the consent values withhold it, you give none, or you say
`limit_ad_tracking: true`), and `limit_ad_tracking: false` when your ID goes. With no signals at all (never set, or cleared with `null`), nothing allows the ID, so the ad request
carries only `limit_ad_tracking: true`. Call it again whenever the player's choices change; it may be called
before `start()`. The values are held in memory only: never logged, saved or put in an event. A kids-mode
game sends none, and plays no partner ads.

**app-ads.txt.** A game on the App Store or Google Play that plays partner ads needs the partner's lines in
the app-ads.txt file on the website its store listing names. The Synxed guides give turms's lines.

## Link to Synxed Hub

The ring's three dots have a "Link account" row (never in a kids-mode game). It opens
a code screen: a code of six characters, good once for 10 minutes, with a QR code of the link that
carries it. The player takes the code to the Synxed Hub app, where they sign in and agree. The code
is asked for with the session's token only when the player taps; nothing about the code, the link
or the tap is stored, logged or sent in an event, and the game learns nothing about who links or
whether this install is linked. A tap on the code copies it to the clipboard. The public API doesn't
change.

## About this ad

While an ad is drawn (and through the sponsor's ident right after it), the player shows an "About this
ad" pill: in the capsule after the time and "Shop now". On the ring it is a row behind the three dots.
On the folded ring it's a screen-reader action. It opens a sheet that says why the listener hears the ad,
in the radio's own words that came with it, and lets them report it for one of five reasons: offensive,
not right for their age, misleading or a scam, too loud, or something else. There's no free-text note.
A report sends only the reason with what the ad's entry named (its slot, source, ad and partner IDs,
advertiser and station) and the session's token, once per ad. Nothing about it is logged, stored or
queued. Opening the sheet never pauses, skips or lowers the ad, and counts no click. Your game does
nothing for it, and the public API doesn't change.

## Back, Escape and a controller's B

While the radio ring, the Hub code screen or "About this ad" is open, Escape, Android's Back and a controller's B button
close it, and the game doesn't receive that press. With none of them open, the game gets it as usual.
`Synxed.is_player_open` is true while one of them is open, and for the rest of the frame in which
the player closes it.

The player takes a press whole: it acts on a back press once, when it starts, never on its repeats.
The press that closes the player is the player's to its end. A press that began before the player
opened is the game's to its end.

The add-on keeps a small node, `SynxedBackKey`, as the last child of the scene tree's root, so it sees
input before the game's own nodes, and marks the presses it takes as handled. A game that reads
input in `_input` on a node added after it (a node added straight to the root, later) or polls
`Input` directly can still see the press. Such a game should treat every press while
`is_player_open` is true as the player's, and wait for back to be up with `is_player_open` false
before it takes a new one:

```gdscript
var _wait_for_new_press := false

func _process(_delta):
    if Synxed.is_player_open:
        _wait_for_new_press = true            # presses now are the player's
    elif not Input.is_action_pressed("ui_cancel"):
        _wait_for_new_press = false           # back is up with the player closed
    if Input.is_action_just_pressed("ui_cancel") and not _wait_for_new_press:
        open_pause_menu()
```

While the ring is open the arrow keys, Enter, Space, a controller's d-pad, its A button and its left stick are the
player's in the same way: your nodes and your interface's focus don't get them. A game that polls `Input` still sees
them, so leave them alone while `is_player_open` is true. A key pressed with Ctrl, Alt or Cmd is your game's.

While the player is open, Android's Back doesn't quit the game (the add-on turns
`quit_on_go_back` off until it closes, then puts it back as the game had it).

## Presses on the player

Everything the player draws sits under one node: the `SynxedPlayer` CanvasLayer (under the `Synxed`
autoload, or your own `player.tscn`). Its controls stop the presses that land on them, so a game
reading presses in `_unhandled_input` never gets them. A game that reads pointer presses in
`_input` can tell a press on the player from its own:

```gdscript
func _on_radio_player() -> bool:
    var hovered := get_viewport().gui_get_hovered_control()
    var player := Synxed.get_node_or_null("SynxedPlayer")
    return hovered != null and player != null and player.is_ancestor_of(hovered)
```

If you placed `player.tscn` yourself, test `is_ancestor_of` against that node instead.

## Screen readers

Every text the player draws is in Godot's accessibility tree as static text, named by its whole text. A
name the player has to cut to fit (drawn with "...") is still read whole. A screen reader gets it where
Godot's accessibility support runs for your game: that is the engine's and your project's setting, and
the add-on changes neither.

The ring is one list of its stations, playlists and shows, with the one that plays marked as selected. Each is chosen
with its press, and where the light lands is said.

The "About this ad" pill, its sheet's reasons, close button and "Send report" are buttons named by their
words. On the folded ring, "About this ad" is a custom action during an ad.

In the capsule's first line the brand label is drawn whole at its own width, and the song's title takes
what's left: drawn up to 15% smaller to stay whole, then cut with "...". When the label leaves no room,
only the label is drawn, and it reads the title too.

## Glass

The glass straight over the game (the small player's pills, the capsule and the ring's dark layer) blurs what is behind it, as the Synxed design draws it, by reading the screen behind
the player once per frame. Layers on the player's own surfaces are drawn without a blur of their own.

## Linear light (HDR 2D)

Godot's 2D blends as the design does by default. With **HDR 2D** on (`use_hdr_2d`, in the Forward+
or Mobile renderer) it blends in linear light, which makes see-through layers look far lighter. The
player notices and corrects for it: the glass over the game blends exactly as in
gamma, the album art's tints are drawn in two passes fitted to match the design over any art, and
its other layers premultiplied. The ring is drawn apart, in gamma, and laid over the game. The Compatibility
renderer ignores HDR 2D and needs nothing.

## What was tested

- **Godot 4.7.2** on macOS, the only Godot version tested. The add-on needs Godot 4.7 or later: the
  decoder uses GDExtension functions that first appear in 4.7.
- The add-on's own tests, and a sample game of ours (not in this repository) exported for macOS and run, on macOS.
- The Opus decoder (libopus 1.5.2) is built for macOS (universal), iOS (device and simulator),
  Android (arm64-v8a, armeabi-v7a), Windows x86_64 and Linux x86_64.
- **Double-precision engine builds** (`precision=double`) aren't supported: the decoder writes
  single-precision audio, so there the radio stays silent.
- **Screen readers:** every text the player draws, the Hub link code included, is static text in
  Godot's accessibility tree, named by its whole text (see "Screen readers"). The tests check what each
  text gives the engine; no screen reader was run against it.

## What the radio costs your game

Measured on a Mac (Apple M4 Pro, 1280×720), with version 0.2.10, before the radio ring:

- up to about 60 ms a second of one core with the player drawn, and nothing to speak of with it hidden;
- about 30 to 35 MB of memory;
- about 0.6 MB of network a minute at Wi-Fi quality.

The radio ring's own script takes about 0.5 ms of a frame while its light runs. No phone was measured.

## What Godot can't tell

- **Wi-Fi or mobile data:** Godot doesn't say. On a phone or tablet the radio takes mobile data's
  32 kbps file; elsewhere the Wi-Fi quality the session names.
- **The device's volume** at zero: Godot doesn't say, so only the game's own mute pauses the radio.
- **The network coming back:** Godot doesn't say, so while the network seems down the add-on tries to
  connect to the radio's server now and then, and when it can, every retry happens at once.
- **The device sleeping:** Godot's own clock stops while the device sleeps, so the add-on also
  watches the device's clock. After a sleep it renews its session and its song list before the next
  song starts, so nothing plays from a list older than the server allows.
- **A share sheet:** on Android, Share opens the device's share sheet with the song's link. On
  macOS, Windows and Linux, Share copies the link, and the time pill reads "Link copied" (on Android
  too, if the sheet can't be opened). On iOS it copies the link. Share
  works for the song shown, playing or waiting paused; while an ad plays, for a song with no share
  link, and in a kids-mode game, it is drawn dimmed and does nothing.

## Storage

The add-on keeps its files in the game's user-data folder, `user://synxed/`: a random install ID,
the player's choices, likes, unsent events, and the encrypted song cache (AES-256 with an HMAC per
file). What it sends to the radio: the install ID, playback events, likes, and, as a session starts and as it asks
for more songs, the device's offset from UTC, the platform and SDK version, the songs of the last hour, the ads heard
today, the songs since the last ad, and what plays and how far it got. The privacy signals a game gives with `set_privacy`, an ad ID among them, go only with ad requests
and are never stored (see "Partner ads and privacy").

- **The cache's key is held by the session.** The cache's own random key is kept
  only wrapped with AES-256-GCM under the `cache_key` each session gives this install of this game,
  so the cache can't be read without a session, and the add-on reads it only while one is running.
  Godot has no platform keystore to put it in, so on a desktop this adds one step for someone who
  copies the files (they'd also need a session's key) rather than stopping a copy.
- Songs are kept, and ads and idents never are. A song fetched ahead that never started goes at the next clean-up. Cached songs are kept for the number
  of days the session gives, never more than 7, and are neither played nor read back once older than
  that, even before they are deleted. The cache holds at most 100 MB (a 2-hour DJ mix at 64 kbps is
  about 58 MB with its covers); when a new file would take it over, the files played longest ago go
  first.
- What belongs to a game (the hourly skips, today's ads, likes, recent songs and the last
  programme) is kept under a hash of its game key, so a test key and a live key, or two games in one
  user-data folder, never share them.
- Unsent events are kept with a hash of the game key they were made under and are sent only under
  that key; another key's wait 7 days, then go.
- While a song plays, each timed send of events carries how much of it has been heard
  (`song_progress`), alone if nothing else waits. It is never stored.

## What stays on the device, and erasing it

The add-on keeps, in the game's user-data folder:
- `user://synxed/state`: the install ID; the songs liked and the likes waiting to be saved; where each
  station had got to, the hour's skips, today's ads and the recent songs; the mute choice; the events not
  yet sent and, while any wait, the token of the radio session they go under, for 12 hours at most; and the
  cache's key, wrapped;
- `user://synxed/cache`: the songs and covers kept to play offline, encrypted.

Uninstalling the game removes them with its user-data folder. To erase all of it without that, from a
"reset" or "delete my data" in your game, call:

```gdscript
Synxed.erase_local_data()
```

The radio stops and sends nothing more, and both folders are deleted with everything in them. It's done
when the call returns. Called from one of the radio's own signals (`song_changed` and the rest), the radio
stops at once and the rest runs as soon as that signal is done, at the latest on the next frame (or when the
game closes, if that comes first). The next `start()` is a first run, with a new install ID. The privacy signals given
to `set_privacy` are never kept on the device, so they stay as the game set them.

Not touched by this call: what Synxed already received under the old install ID. It stays. Unless
the player linked the game to Synxed Hub, Synxed can't find it from anything they could tell us: see
https://synxed.com/legal/privacy.

## The radio service

The add-on talks to the Synxed production radio, `https://radio.synxed.com`, where the keys from the
portal work, in debug and release builds alike. Nothing needs setting for it, and the radio never
switches by itself.

## Song names in other scripts

The player's own words are English. A song's title and artist are shown as the radio sends them, with nothing for a
game to set:

| Script | Drawn with |
|---|---|
| Latin (Vietnamese, Turkish, Polish and the rest), Cyrillic | Onest, the player's own font |
| Arabic, Persian, Hebrew | Noto Sans Arabic and Hebrew, carried by the add-on, on every platform; read right to left |
| Chinese | the system's own Chinese font, asked for by name: Hiragino Sans GB (macOS, iOS), Microsoft YaHei (Windows), Noto Sans CJK SC or Droid Sans Fallback (Android, Linux) |
| Japanese (a name with kana, or any Chinese characters in a game whose locale is Japanese) | the system's own Japanese font, asked for by name: Hiragino Sans (macOS, iOS), Yu Gothic (Windows), Noto Sans CJK JP or Droid Sans Fallback (Android, Linux) |
| Korean, Greek, Thai, Devanagari (Hindi), Armenian, Georgian | the system's own fonts, through Godot's system font fallback |

Greek, Thai, Hindi, Armenian, Georgian, Chinese, Japanese, Korean, Arabic and Hebrew names were checked on macOS and
on Android 17, in an exported build on each, and find a font on both. Windows, Linux and iOS weren't run. A Linux system needs Noto Sans CJK installed for Chinese and
Japanese, and fonts of its own for the last row. Without them those letters draw as empty boxes, as emoji do everywhere.

**On Android, Chinese names are drawn in Japanese character forms.** None of the names above is found there, and
Godot's own font fallback takes the system's CJK font in its Japanese forms for every Chinese character. Japanese names
are drawn as they should be.

A name of Chinese characters alone, with no kana, could be Chinese or Japanese: the same letters are drawn differently
in each. The player draws it in Japanese forms when the game's locale is Japanese (`TranslationServer.get_locale()` is
`ja`, or `ja_` or `ja-` and a region), and in Chinese forms otherwise. A game that sets its locale with `TranslationServer.set_locale` gets
this with nothing more to do. Only a kana letter makes a name Japanese: the middle dot (・) and the long-vowel mark
(ー) appear in Chinese names too, so on their own they leave a name Chinese.

## Licences

The add-on is under the Synxed SDK Licence (`addons/synxed/LICENSE`). It bundles the Onest font,
with Noto Sans Arabic and Noto Sans Hebrew for the letters it doesn't have, and Bebas Neue for the names on the ring (all under the SIL Open Font Licence), libopus (BSD licence) and the player's icons drawn from Lucide's (`link`,
`check`, `share-2`, `list-plus`, `shuffle`, `skip-forward`, `play`, `heart`, `circle-pause`, `info` and `repeat`: ISC licence;
Lucide's Feather-derived icons also carry Feather's MIT licence); their licences are in
`addons/synxed/THIRD-PARTY-NOTICES`, word for word. The add-on's editor plugin puts both files into
every export of your game, at `res://addons/synxed/LICENSE` and
`res://addons/synxed/THIRD-PARTY-NOTICES`. If your game lists the licences of what it ships (in its
credits, say), include these. The source can be read, but it isn't open source: the licence says what you may do with it. An open-source game may
keep the add-on in its repository, unmodified and with its `LICENSE`.
