operun Hue

Install
1. Drag "operun Hue" onto "Applications".
2. Open "operun Hue" from the Applications folder.

The app has no window and no Dock icon: it shows up as a light bulb in the menu
bar.

First start
The app is signed ad hoc, not notarized, so macOS may refuse to open it the
first time. Either allow it under System Settings > Privacy & Security >
"Open Anyway", or run this in Terminal and open the app again:

xattr -dr com.apple.quarantine "/Applications/operun Hue.app"

macOS then asks whether operun Hue may find devices on your local network.
Allow it, otherwise the app cannot reach the bridge. The setting is under
System Settings > Privacy & Security > Local Network.

Pair a bridge
Choose "Pair Bridge…" in the menu, choose the bridge and press the link button
on the bridge when the app asks for it. The app then writes the bridge and all
its scenes to ~/.config/operun-hue/config.json. Choose "Show Config File" in
the menu and delete the lines of the scenes you do not want in the menu.

Pair each bridge once, while the Mac is on its network. The menu then shows
the scenes of whichever bridge answers.

Start at login
Choose "Open at Login" in the menu.

Requires macOS 14 or later on Apple Silicon.
