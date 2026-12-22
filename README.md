<img src="docs/icon.png" width="96" alt="">

# BlockParty

Finds your Last.fm neighbours, the listeners whose taste is closest to yours, and
turns what they're playing into playlists that keep themselves up to date.

- **Mac**: builds Spotify playlists, with a full update every morning.
- **iPhone**: builds Spotify and Apple Music playlists.

You use your own Last.fm, Spotify and Apple Music accounts. There is no BlockParty
server: your data stays on your devices.

![The Block: your neighbours, what they're playing now and the artists you share](docs/screenshots/block.png)

| | |
|---|---|
| ![Playlists](docs/screenshots/playlists.png) | ![History](docs/screenshots/history.png) |
| **Playlists**: seven recipes, from what's playing now to all-time classics. | **History**: every track added, and whose listening put it there. |
| ![Neighbour](docs/screenshots/neighbour.png) | ![Settings](docs/screenshots/settings.png) |
| **Neighbour**: shared artists, charts and match over time. | **Settings**: accounts, credentials and how often to rebuild. |

| | | | |
|---|---|---|---|
| ![iPhone: The Block](docs/screenshots/iphone-block.png) | ![iPhone: Playlists](docs/screenshots/iphone-playlists.png) | ![iPhone: History](docs/screenshots/iphone-history.png) | ![iPhone: Settings](docs/screenshots/iphone-settings.png) |

<sub>Screenshots use demo mode (`BlockParty.app/Contents/MacOS/BlockParty --demo`): invented listeners, artists and tracks.</sub>

## Playlists

| Playlist | What's in it |
|---|---|
| Block Party Radio | Your neighbours' latest scrobbles |
| Top of the Block | Most played in the last 30 days |
| Year on the Block | Most played in the last 12 months |
| Block Classics | Most played of all time |
| Block Consensus | Tracks two or more neighbours share |
| Loved on the Block | Recently loved tracks |
| Fresh to You | Neighbour favourites by artists you've never played |
| Spotlight | One neighbour's essentials; make one from their page |

## Create a Spotify app

Needed on the Mac, and on iPhone if you want Spotify playlists.

1. Create an app at [developer.spotify.com/dashboard](https://developer.spotify.com/dashboard) and tick **Web API**. Spotify requires the app's owner to have Premium.
2. Add the redirect URI for each device you use:
   - Mac: `http://127.0.0.1:43117/callback`
   - iPhone: `blockparty://callback`
3. Copy the **Client ID**. BlockParty doesn't use the client secret.

## Mac app

Requires macOS 15+, Xcode 16+, a *Developer ID Application* certificate, and
[Vault](https://github.com/stephenmolnar/vault), which holds your Client ID and
Last.fm login.

### 1. Give BlockParty access in Vault

In your Vault checkout, add this to `shared/inventory.json`, using your own bundle
prefix, then run `Vault/deploy.sh`.

Under `secrets`:

```json
"spotifyClientId": {
  "kind": "apiKey", "issuer": "spotify", "displayName": "Spotify Client ID",
  "issuerURL": "https://developer.spotify.com/dashboard",
  "description": "Client ID of your BlockParty Spotify app."
},
"lastfmUsername": {
  "kind": "apiKey", "issuer": "lastfm", "displayName": "Last.fm username",
  "issuerURL": "https://www.last.fm/login", "description": "Last.fm login name or email."
},
"lastfmPassword": {
  "kind": "password", "issuer": "lastfm", "displayName": "Last.fm password",
  "issuerURL": "https://www.last.fm/login", "description": "Signs BlockParty back in when Last.fm logs it out."
}
```

Under `apps`:

```json
"com.yourname.blockparty": {
  "displayName": "BlockParty",
  "scopes": ["spotifyClientId", "lastfmUsername", "lastfmPassword"],
  "capabilities": ["stage"]
}
```

### 2. Install

```bash
git clone https://github.com/stephenmolnar/blockparty.git && cd blockparty/BlockParty
cp local.conf.example local.conf   # bundle ID, signing identity, Vault's bundle ID
./deploy.sh                        # builds and installs /Applications/BlockParty.app
```

`BUNDLE_ID` must match the entry you added to Vault, and `SIGN_IDENTITY` must be from
the team that signed Vault.

### 3. Connect

1. In **Settings**, enter your Last.fm username and sign in.
2. Paste your Spotify Client ID and press **Send to Vault**. Approve it in Vault.app → Pending, then press **Recheck**.
3. Press **Connect Spotify**.
4. Optional: send your Last.fm login to Vault too, so BlockParty can sign itself back in.

The first pass reads every neighbour's charts at a pace Last.fm accepts. With a large
block it can take an hour or more.

### Daily update

`deploy.sh` installs a LaunchAgent that runs a full update at 6 AM and opens BlockParty
if it's closed. Change the time in `BlockParty/launchd/daily.plist`, or set
`DAILY_UPDATE=0` in `local.conf`, then run `./deploy.sh` again.

## iPhone app

Requires iOS 18+, Xcode and an Apple Developer team. Vault isn't needed: credentials
are typed into the app and kept in the iPhone's Keychain.

```bash
cd BlockPartyMobile
cp local.conf.example local.conf   # set DEVELOPMENT_TEAM and BUNDLE_ID
./deploy.sh                        # or ./deploy.sh --sim for the simulator
```

For Apple Music playlists you need a subscription, and **MusicKit** turned on under
*App Services* for your App ID at
[developer.apple.com](https://developer.apple.com/account/resources/identifiers).

## Where your data lives

| What | Mac | iPhone |
|---|---|---|
| Spotify Client ID, Last.fm login | Vault | Keychain |
| Spotify session | `~/Library/Application Support/BlockParty/`, readable only by you | App container |
| Neighbours, history, log | `~/Library/Application Support/BlockParty/` | App container |

Last.fm has no API for neighbours, so BlockParty reads its web pages in a hidden
browser view. It can break when Last.fm changes its site.

## License

[MIT](LICENSE). Not affiliated with Last.fm, Spotify or Apple.
