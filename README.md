# Ad free player

A small music player that lives in your Mac's menu bar. Search for any song, or let it pick songs for you based on what you listen to.

No browser window, no Dock icon, no account needed.

<p>
  <img src="docs/menu.png" width="300" alt="Dark menu with the song that is playing, buttons, search with a microphone, and songs for you">
  <img src="docs/popup.png" width="340" alt="Popup with the song name and Stop, Pause and Next song buttons">
  <img src="docs/search.png" width="300" alt="Search box with a list of songs">
</p>

## Set it up

You need a Mac with macOS 13 or newer. Open Terminal and run:

```bash
git clone https://github.com/harshith444/ad-free-player.git
cd ad-free-player
./install.sh
```

A **music note** appears in your menu bar. Click it, choose **Search for a song…**, and pick something to play.

If your Mac asks to install Apple's Command Line Tools, say yes, wait for it to finish, then run `./install.sh` again.

## What it does

- **Search:** songs show up as you type, in about half a second. Pick one to play it.
- **Queue:** next to every song (in the menu: point at it, or right-click) are *Play next*, *Add to queue* and *Add to playlist*. Queued songs play before the suggestions.
- **Playlists:** make, rename and delete them, drag songs into order, play all or mix. They stay on your Mac, in `~/Library/Application Support/Ad free player/playlists.json`.
- **Voice search:** click the microphone and say a song, movie or singer. The music waits while it listens. Apple turns your voice into words, and may use its servers for that.
- **Songs for you:** songs based on your listening. The list keeps going as you scroll. Songs you have already heard or been shown are left out, and the reload symbol gives you a new set.
- **Keeps going:** when your songs run out, it plays the next one from your list.
- **Popup:** shows each new song, with Stop, Pause, Next and search. It never takes over your screen or your typing. Esc, or a click anywhere else, closes it.
- **Open at login:** turn it on from the music note menu. It stays silent until you press Play.

## How it works

There are two apps:

| App | Job |
|---|---|
| **Ad free player** (this project) | The menu, popup, search box and suggestions |
| **[Pear Desktop](https://github.com/pear-devs/pear-desktop)** | Plays the music from YouTube Music, hidden, with its own ad blocking |

Think of Pear as the music system and this app as the remote control. The installer downloads Pear for you. It shows up as "YouTube Music" in your Applications folder.

| File | What is in it |
|---|---|
| `Sources/engine.swift` | Talks to Pear |
| `Sources/player.swift` | Menu bar icon, menu, play, pause and skip |
| `Sources/taste.swift` | Remembers your listening and picks songs |
| `Sources/deck.swift` | The menu that opens from the music note |
| `Sources/look.swift` | Colours, buttons and panels |
| `Sources/voice.swift` | Voice search, for the Mac and the iPhone |
| `Sources/search.swift` | Search box |
| `Sources/popup.swift` | Song popup |
| `Sources/main.swift` | Starts the app, plus test modes |

## Good to know before you install

- **Pear isn't checked by Apple.** The installer makes sure the download is exactly the version this app was tested with (3.12.1), but you are trusting Pear's makers.
- **If you already use Pear,** this app changes its settings: the window stays hidden, ad blocking and local control are turned on, and automatic updates are turned off.
- **Ad blocking may go against YouTube's terms.** That is your decision to make.
- **Tested on** an Apple silicon Mac with macOS 26. Intel Macs should work but haven't been tried.

## iPhone app: Hell NO

The `iPhone` folder has **Hell NO**, the same player for iPhone (iOS 18 or later): search, songs picked for you, a library of about 130 Telugu, Hindi and English lists, and the player.
Songs keep playing with the screen locked or while you use other apps, and the lock screen buttons work. Sound goes to any Bluetooth or AirPlay speaker, or your car.

It needs no Pear. YouTube Music's own phone page plays hidden inside the app, without an account.

- **Search:** a song, film or singer, or just a mood: *mass songs*, *new telugu songs*, *90s melody*, *arijit sad songs*, *songs like buttabomma*. For a mood it mixes the songs from playlists by different people, the ones most of them agree on first. Mixes are kept for a day.
- **Modes:** ready-made playlists for driving, feeling low, a party, devotion and a slow day, in Telugu and mixed with Hindi. Their songs come with the app.
- **Playlists:** make your own, add songs with the `···` button, change the order.
- **Queue:** `···` next to a song has *Play next* and *Add to queue*. Queued songs play before the rest of the list and the suggestions.
- **Heart:** puts a song in *Liked songs*. Audius songs whose artist allows downloads are also saved offline by themselves.
- **Live radio:** 38 Telugu, Hindi and English stations that don't need YouTube. If two songs in a row don't start, the app changes to radio by itself. Stations can play their own ads.
- **New artists:** free songs from [Audius](https://audius.co).
- **Offline songs:** add your own MP3 or M4A files, or save Audius songs whose artist allows downloads. YouTube songs can't be saved.

You need [Xcode](https://apps.apple.com/app/xcode/id497799835), signed in under **Xcode > Settings > Accounts**, and **Developer Mode** on in the iPhone's **Settings > Privacy & Security**. Connect the iPhone, unlock it, then:

```bash
brew install xcodegen
./iPhone/install.sh
```

With a free Apple account the app stops opening after 7 days; run `install.sh` again, or run `./iPhone/renew.sh setup` once and your Mac renews it for you, once a day (`./iPhone/renew.sh remove` stops that). It also runs `./iPhone/check.sh` four times a day, which tries the app silently in a simulator and says what is broken if YouTube changed something. With a paid developer account it lasts a year.

## Privacy

- Your listening history stays on your Mac, in `~/Library/Application Support/Ad free player/listening.json`.
- To find suggestions, the app sends YouTube Music the IDs of a few songs you played, without any account.
- When you search, the words you type go straight to YouTube Music, without any account.
- Only apps on your own Mac can reach Pear's controls, and they need a random key made on your Mac.

## Update

```bash
git pull
./install.sh
```

## Remove

```bash
./uninstall.sh
```

This moves the app and your listening history to the Trash. Pear stays, in case you use it for something else.

## If something goes wrong

| Problem | Try this |
|---|---|
| No music note | Your menu bar may be full, and macOS hides icons behind the notch. Remove one or two, or open the app again to get the popup. |
| "Couldn't play music" | Check your internet, then press Play. |
| Still nothing | Look at `/tmp/ad-free-player.log`. |

This is a personal project. It is not connected to YouTube, Google or Pear Desktop.
