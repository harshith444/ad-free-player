# Ad free player

A small music player that lives in your Mac's menu bar. Search for any song, or let it pick 10 for you based on what you listen to.

No browser window, no Dock icon, no account needed.

<p>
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
- **Songs for you:** always 10 songs based on your listening. Songs you have already heard or been shown are left out.
- **Keeps going:** when your songs run out, it plays the next one from your list.
- **Popup:** shows each new song, with Stop, Pause, Next and search. It never takes over your screen or your typing.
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
| `Sources/taste.swift` | Remembers your listening and picks 10 songs |
| `Sources/search.swift` | Search box |
| `Sources/popup.swift` | Song popup |
| `Sources/main.swift` | Starts the app, plus test modes |

## Good to know before you install

- **Pear isn't checked by Apple.** The installer makes sure the download is exactly the version this app was tested with (3.12.1), but you are trusting Pear's makers.
- **If you already use Pear,** this app changes its settings: the window stays hidden, ad blocking and local control are turned on, and automatic updates are turned off.
- **Ad blocking may go against YouTube's terms.** That is your decision to make.
- **Tested on** an Apple silicon Mac with macOS 26. Intel Macs should work but haven't been tried.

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
