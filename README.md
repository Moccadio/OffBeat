<div align="center">

<img src="assets/icon/icon.png" alt="OffBeat logo" width="120">

# OffBeat

**Your music, offline.** A music player for Android and Windows, built with Flutter.

![Flutter](https://img.shields.io/badge/Flutter-161a19?style=flat-square&logo=flutter&logoColor=47d4a9)
![Android](https://img.shields.io/badge/Android-161a19?style=flat-square&logo=android&logoColor=47d4a9)
![Windows](https://img.shields.io/badge/Windows-161a19?style=flat-square&logo=windows11&logoColor=47d4a9)
![Version](https://img.shields.io/badge/version-1.10.0-47d4a9?style=flat-square&labelColor=161a19)

</div>

No account, no tracking. OffBeat plays the music files that are already on
your device: MP3, M4A, FLAC, WAV, OGG and Opus. The internet is only used
when you ask for it: a cover search (iTunes, Google Images), lyrics
(LRCLIB), the karaoke model, fetched once, or, on a laptop, finding,
playing and downloading songs from YouTube. There, a search in the Library
for a song you don't have goes on to YouTube by itself. It also looks on
GitHub for a new version when it opens.

## Features

**Playing**
- Mini player, Now Playing, a queue you can drag, swipe and jump in
- Shuffle, repeat (off / all / one), fade between songs, sleep timer
  (also "after this song")
- A file that can't be played is skipped to the next song
- Keeps playing in the background, with controls in the notification, on
  the lock screen and on headset buttons (Android); pauses for calls and
  when headphones are unplugged
- Continues where you left off
- On a laptop, keeps playing when the screen turns itself off; Now Playing
  keeps the screen on, until 5 minutes after the music stops

**Songs from YouTube**
- On the phone, search in the Library or paste a link there; on Windows also
  on the **Download** page. A link (SoundCloud and many other sites work
  too) shows its song first. Then play it, queue it or download it; a
  download is saved with its title, artist and cover
- The Library's search goes on to YouTube when you don't have the song; when
  you do, press Enter to look there too
- Click a result to play it without saving it. A song takes some ten to
  twenty seconds to fetch, now and then longer; the first two results are
  fetched as soon as they show, and play at once when they say **Ready**. On
  mobile data the phone waits until you tap (Settings › Library)
- **Add to queue** and **Play next** fetch songs while another one plays, so
  the next starts without a wait. They share one queue with your library's
  songs; a small cloud marks them
- Played songs are kept apart from your library, in at most 1 GB; the ones
  not played for longest go first. Download a song to edit it, or to put it
  in Favorites or a playlist
- This leans on [yt-dlp](https://github.com/yt-dlp/yt-dlp), fetched the first
  time and kept up to date. When YouTube changes something, it can stop
  working until yt-dlp catches up

**Library**
- Scans your music folders (subfolders too); **Rescan** picks up new and
  deleted files
- Favorites, playlists with your own cover, search and sort, albums,
  artists and folders; search marks the words that match
- Hide single songs or whole folders; the files stay on the device
- Deleted songs wait 30 days in the **Trash**, and come back with their
  favorite, playlists and plays
- Edit tags (title, version, artist, featuring, album, genre, year, ...),
  the cover (from a file, an online search or a pasted picture, with
  cropping) and the file name, written into the file. On a laptop the song
  keeps playing while you save. Leaving with unsaved edits asks first
- Library check: music files that were left out of the library, and why

**Lyrics**
- Synced lyrics from `.lrc` files, the song's tag or LRCLIB
- A song without lyrics: **Find lyrics** online or **Paste my own**, right
  from the player
- Sync lyrics yourself by tapping along, with romaji under each line, and
  instrumental breaks (the B key on a laptop)
- **Edit** above the lyrics puts them right without leaving the player: find
  other lyrics, fix a line's timing, or remove only the translation or your
  own romaji, with Undo
- Fix any other line's timing, or add a break, by holding (right-clicking) it
- **Sort lines** for lyrics pasted with romaji and a translation mixed in:
  each line is guessed as lyrics, romaji, translation or skip, and you can
  correct it before saving
- Romaji for Japanese and Korean lyrics, and translations shown under each
  line

**Sound**
- Speed and pitch, and an equalizer with presets and bass boost
  (Android and Windows). A speed or pitch set without Remember stays for the
  next songs too
- Natural vocals: a higher or lower pitch keeps the singer's own voice
  instead of a chipmunk or a slowed-down one, made on the device in a few
  seconds; the voice colour (thinner or heavier) can be changed too. On
  Windows the singer is taken out of the music first, so there is less echo
  and the voice colour leaves the music as it was; on Android too, for songs
  that are there for karaoke
- **Remember** keeps a song's speed, pitch, voice colour and natural vocals;
  it plays that way from its first moment, every time
- Karaoke: an AI model on the laptop takes the singer out of the song. There,
  turning it on or off switches at once, without a pause. The phone gets its
  songs from the laptop over Wi-Fi and keeps them (500 MB to 4 GB, as you
  choose), so they play anywhere. A song keeps its karaoke after you edit its
  tags, cover or lyrics

**More**
- Replay, your month and year told as cards: time listened, when you
  listen, top artist, top songs, songs new to you, your busiest day, your
  longest streak, a song on repeat, and whether you stick to favourites or
  roam. Your top song plays behind it; every card can be shared as a picture
- Laptop layout (sidebar, song table, player bar) and keyboard shortcuts
- Sync the phone and the laptop over Wi-Fi, no internet needed. Pair them
  once by comparing a number on both screens; everything between them is
  encrypted, and neither talks to anyone else. Songs are matched by how they
  sound, and you choose which copy to keep
- Home screen widget (Android)
- Ringtone cutter (Android)
- Dark, light or system theme; skins, an accent color, or one that follows
  the playing song's cover

### Keyboard shortcuts

| Key | Action |
|---|---|
| Space / K | Play / pause |
| ← / → | Back / ahead 5 seconds |
| J / L | Back / ahead 10 seconds |
| Shift + P / Shift + N (or Ctrl + ← / →) | Previous / next song |
| ↑ / ↓ · M | Volume · mute |
| 0 – 9 | Jump to that tenth of the song |
| F (or Ctrl + Enter) · C | Now Playing · lyrics |
| Q · S · R | Queue · shuffle · repeat |
| Ctrl + D · Ctrl + F | Favorite · search |
| ? | All shortcuts |
| Esc | Close what's on top |
| Media keys | Play/pause, previous, next |

## Install

Download the latest version from
[Releases](https://github.com/Rai9189/OffBeat/releases): the APK for
Android, the zip for Windows.

**Windows** (10 version 1809 or later, or 11; 64-bit):

1. Unzip the whole zip into a folder of its own, e.g. `C:\Apps\OffBeat`.
   Don't run it from inside the zip: `OffBeat.exe` needs every file next to
   it. Nothing else needs installing; the Visual C++ runtime comes along.
2. Run `OffBeat.exe`. Windows may say "Windows protected your PC", as the
   app isn't signed: choose **More info › Run anyway**. It asks only once.
3. Optional: right-click `OffBeat.exe` › **Show more options › Send to ›
   Desktop (create shortcut)**, or pin it to Start.

Karaoke and natural vocals fetch an AI model (about 65 MB) the first time, so
that needs the internet once. Taking a song apart takes about half a minute
on a recent laptop and longer on an older one (twice that for a song the
phone asks for); after that the song is kept and plays at once.

To update, close OffBeat and unzip the new version over the old folder. Your
library, playlists and settings are kept elsewhere (`Documents\offbeat.sqlite`
and `%APPDATA%\com.rai9189\OffBeat`), so they stay.

**Android, coming from 1.2.1 or earlier:** since 1.3.0 OffBeat is signed
with a new key, so the new version can't update the old app in place. Open
Settings › Backup & restore › **Back up everything**, uninstall OffBeat,
install the new version, then use **Restore from file**. Your music files are
not touched. From 1.3.0 on, each update installs over the last one.

From 1.7.0 on, OffBeat looks for a new version by itself and tells you;
**Update** downloads it, checks it and installs it. On a laptop the old
version comes back when something fails.

## Run

```bash
flutter pub get
flutter run            # pick your phone or "Windows" as the device
```

## Test

```bash
flutter analyze
flutter test
```

## Build and install

### Android APK

1. One time: create a release key and keep it (and its passwords) safe.
   If it is lost, updates can't be installed over the old app.

   Run it in a normal terminal window: it asks for the password and won't
   work where it can't read typing.

   ```bash
   keytool -genkey -v -keystore C:\Users\<you>\offbeat-release.jks -keyalg RSA -keysize 2048 -validity 10000 -alias offbeat
   ```

2. Create `android/key.properties` (it is git-ignored, never commit it):

   ```properties
   storePassword=<password>
   keyPassword=<password>
   keyAlias=offbeat
   storeFile=C:/Users/<you>/offbeat-release.jks
   ```

   `keyPassword` must be the same as `storePassword` (keytool keeps one
   password for both). If they differ, the build fails with "Given final
   block not properly padded".

3. Build and install:

   ```bash
   flutter build apk --release
   flutter install            # or copy the APK to the phone
   ```

   The APK is `build/app/outputs/flutter-apk/app-release.apk`.
   Without `key.properties` a release build stops: an APK signed with the
   debug key wouldn't install over the real one.

### Windows

```bash
flutter build windows --release
```

Copy the whole `build/windows/x64/runner/Release/` folder (the `.exe` needs
the files next to it), e.g. to `C:\Apps\OffBeat`, and create a shortcut to
`OffBeat.exe` on the desktop or in the Start menu.

The build puts the Visual C++ runtime DLLs (`msvcp140*.dll`,
`vcruntime140*.dll`, `concrt140.dll`) in that folder too
(`windows/CMakeLists.txt`), so the folder runs on other laptops as it is.
To share it, zip the folder's contents, leaving out any shortcut you made
in it.

## Project layout

```
lib/
├── main.dart           # entry point: audio service, audio session, ProviderScope
├── app.dart            # MaterialApp, themes, keyboard shortcuts
├── core/               # theme colors, helpers (durations, search/sort, .lrc)
├── models/             # Song, Playlist, repeat mode
├── services/           # audio handler, library scanner, lyrics, transfer
│   └── storage/        # drift database + repositories
├── providers/          # Riverpod state the UI listens to
├── screens/            # full pages
└── widgets/            # reusable UI pieces
native/stretch/         # C++ pitch and formant shifting for natural vocals (Android and Windows)
assets/logo/            # logo (SVG); colors live in lib/core/theme.dart
assets/icon/            # icon and splash PNGs (from tool/render_icons.py)
```

Rule of thumb: screens and widgets never use just_audio or drift directly.
They go through providers and repositories.

After changing a database table, regenerate the drift code:

```bash
dart run build_runner build
```

## License

OffBeat is free software under the [GNU GPL 3.0](LICENSE). Its Android app
includes [youtubedl-android](https://github.com/yausername/youtubedl-android),
which has the same license.
