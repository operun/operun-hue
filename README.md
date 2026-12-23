# operun Hue

A small macOS menu bar app that switches a few chosen Philips Hue scenes. It talks to the Hue bridges on the local network through their own HTTPS API (CLIP API v2), without a Hue account and without the cloud.

A click on the light bulb in the menu bar shows the scenes of the bridges that answer on the current network, grouped by room or zone. Several bridges, for example office and home, can be in the config file; the menu shows the ones that are reachable where the Mac is.

| Menu | Meaning |
| --- | --- |
| room or zone (grey) | Heading of the items below it; with more than one reachable bridge it starts with the bridge name |
| scene name | Recalls the scene or smart scene |
| "Off" | Turns the room or zone off |
| "… (not found)" | The bridge has no such room, zone or scene (anymore) |
| "Show Config File" | Shows `~/.config/operun-hue/config.json` in the Finder |
| "Pair Bridge…" | Pairs a bridge and writes it with all its scenes into the config file |
| "Open at Login" | Starts the app at login |

If switching fails, the light bulb is crossed out and the first line of the menu gives the reason until the menu closes. A bridge that answers but refuses the app, for example after its certificate or app key changed, shows a grey line with the reason. Bridges that do not answer are left out; if none answers, the menu says "No Hue bridge reachable".

The app checks the bridges at launch, two seconds after a network change or wake from sleep, and when the menu opens if a bridge is not ready or was last checked more than 30 seconds ago.

## Requirements

macOS 14 or later on Apple Silicon and a square Hue bridge (v2); the round v1 bridge has no API v2. Building needs Xcode or the Command Line Tools (`xcode-select --install`).

## Download

Download the DMG of the latest version from the [releases page](https://github.com/operun/operun-hue/releases), or with the GitHub CLI:

```
gh release download -R operun/operun-hue --pattern '*.dmg'
```

Open the DMG and drag "operun Hue" onto "Applications". A DMG downloaded with `gh` starts right away. The app is signed ad hoc, not notarized, so macOS blocks the first start of a DMG downloaded in the browser: allow it under System Settings > Privacy & Security > "Open Anyway", or remove the quarantine flag:

```
xattr -dr com.apple.quarantine "/Applications/operun Hue.app"
```

The DMG also contains a `README.txt` with these steps, from `DMG/README.txt`.

## Build and run

```
bin/build
open "build/operun Hue.app"
```

`bin/build` renders the app icon with `Icon/make-icon.swift`, compiles `Sources/*.swift` with `swiftc` for macOS 14 on Apple Silicon, puts the binary, `Info.plist` and the icon into `build/operun Hue.app` and signs the bundle ad hoc. `bin/build --dmg` also packs the app and `DMG/README.txt` into `build/operun-hue-<version>.dmg`, the file a release ships. The app has no Dock icon; quit it from its menu. After a rebuild, quit the running app and open it again.

At the first connection to a bridge, macOS asks whether operun Hue may find devices on the local network. Allow it; the setting is under System Settings > Privacy & Security > Local Network.

## Install and start at login

Install a release from its DMG (see Download), or copy a build:

```
rm -rf "/Applications/operun Hue.app" && cp -R "build/operun Hue.app" /Applications/
open "/Applications/operun Hue.app"
```

Then choose "Open at Login" in the menu; the app shows up in System Settings > General > Login Items. Enable it from the installed copy, not from `build/`, because the login item points to the app at its current location.

## Pairing

Choose "Pair Bridge…" while the Mac is on the network of the bridge. The dialog lists the bridges it finds with Bonjour; choose one or enter its address, a host name or an IP address. Then press the link button on the bridge; the app waits up to two minutes. It writes the bridge into the config file with its name, address, app key and certificate fingerprint, a line for each scene and an "Off" line for each room and zone that has scenes. Delete the lines you do not want in the menu.

Pair each bridge once. Pairing a bridge that is already in the config file replaces its address, app key and certificate fingerprint and keeps its menu items; that is the fix when the menu says "pair the bridge again". Pairing rewrites the config file, so comments in it are lost; the previous version is kept as `config.backup.json`.

## Configuration

`~/.config/operun-hue/config.json`, as "Pair Bridge…" writes it (two bridges in [config.example.json](config.example.json)):

```
{
  "bridges": [
    {
      "name": "Office",
      "id": "001788FFFE000001",
      "host": "001788000001.local",
      "appKey": "…",
      "certSHA256": "…",
      "items": [
        { "room": "Office", "scene": "Concentrate" },
        { "room": "Office", "scene": "Relax", "label": "Evening" },
        { "room": "Office", "off": true }
      ]
    }
  ]
}
```

| Key | Meaning |
| --- | --- |
| `name` | Name of the bridge in grey lines and headings; the name from the Hue app when paired |
| `id` | Bridge ID; pairing the same bridge again updates this entry |
| `host` | Address of the bridge: `<mac>.local` from Bonjour, or an IP address |
| `appKey` | Key the bridge issued when its link button was pressed |
| `certSHA256` | SHA-256 fingerprint of the bridge certificate; the app accepts no other certificate |
| `items` | Menu items in menu order, grouped by room or zone |
| `items[].room` | Room or zone, as named in the Hue app |
| `items[].scene` | Scene or smart scene of that room or zone |
| `items[].off` | `true` turns the room or zone off instead |
| `items[].label` | Menu title instead of the scene name or "Off" |

Names match regardless of case and of spaces around them. The app reads the file every time the menu opens, so a change applies at once. Comments (`//`) and a comma after the last entry are allowed, so deleting an item line never breaks the file. If the file is not valid, the first line of the menu says what is wrong and the menu keeps the last valid state.

## Troubleshooting

- "No Hue bridge reachable" although the Mac is on the network of the bridge: check System Settings > Privacy & Security > Local Network. macOS treats every ad hoc signed build as a new app and may ask again after a rebuild.
- The bridge is not found by its `.local` name: some networks block Bonjour. Set `host` to the IP address of the bridge, best a fixed one from the router.
- "pair the bridge again": choose "Pair Bridge…" and pair the bridge again; its menu items stay.

### Stable code signature (optional)

Create a self-signed certificate once in Keychain Access (Certificate Assistant > Create a Certificate, certificate type "Code Signing", for example named "operun Hue Local"). Building with it lets macOS keep the Local Network permission across rebuilds:

```
SIGN_IDENTITY="operun Hue Local" bin/build
```

## Release

Collect the changes under `## [Unreleased]` in [docs/CHANGELOG.md](docs/CHANGELOG.md). Then, on `main`:

```
bin/release
```

The script asks for the next version (minor by default, or patch, major or custom) and builds the app as a check. It then turns `[Unreleased]` into the new version with today's date, sets the version in `Info.plist`, commits "Release vX.Y.Z" and tags `vX.Y.Z`. After asking, it pushes both.

The tag starts [.github/workflows/release.yml](.github/workflows/release.yml). It builds the DMG on a macOS runner and publishes a GitHub release with the DMG, using the version's changelog section as release notes. The workflow stops if the tag and the version in `Info.plist` differ.

## License

operun Hue is released under the [MIT License](LICENSE). The light bulb of the app icon, `Icon/bulb.svg`, is from [Doodle Icons](https://khushmeen.com/icons.html) by Khushmeen Sidhu, released under CC0.

It is an independent project, not affiliated with or endorsed by Signify or Philips. "Philips Hue" and "Hue" are trademarks of their respective owners.
