# Use WolkaraForever on iPhone

> Verified: 2026-11-21 · Source: `8375cbb`

WolkaraForever can run on an iPhone that meets the [installation requirements](INSTALLATION.md). Plan storage and controls before downloading a game.

## Choose the phone interface

1. Open **Launcher Manager**.
2. Choose **iOS** (or **Automatic** on an iPhone 17 Pro Max / slab iPhone, or **iOS on Duo** on a Duo).
3. Under **Interface Setup → Create**, choose **iPhone Action (widescreen floating + action cluster)** to enable floating movement/camera sticks, a dedicated native **Jump (`A`)** button beside the action arc, and keep-free zones carved around the right-thumb action cluster, left quick bar, Dynamic Island edge, top HUD, and bottom chat strip.
4. Open **Add-on Manager** and install the bundled **WolkaraRoue** add-on. On 19.5:9 slab iPhones (such as iPhone 17 Pro Max), WolkaraRoue automatically selects the **iPhone Action** layout with Dynamic Island and Home Indicator safe margins.

You can later return to **iPadOS**. The choice changes the interface only.

## Customize action bars and touch controls

- **Action Cluster (in-game, out of combat):** Tap **Edit** under the right-side menu button (or run `/mobile cluster edit`) to open the floating button editor:
  - Tap **`+ Add`** (or the translucent **`+`** ghost slot on the arc) to add up to 16 circular buttons across curved inner and outer arcs.
  - Tap **`− Remove`** or the red **`×`** badge on any button to delete that specific button cleanly across all 3 sets.
  - Drag any button freely with grid snapping, resize individual buttons (`−` / `+`), tap **`Bind`** (or tap a button) to assign spells, items, potions, mounts, macros, or built-in actions, tap **`Snap arc`** to realign into a curved arc, and tap **`Save & Exit`** to persist your layout.
  - Tap the **`1/3`** set switcher beside the primary button to switch between 3 full 16-slot skill sets even mid-combat.
- **Native Touch Overlay:** Open the in-game touch controls settings sheet to tap **iPhone Action preset**, adjust opacity and sensitivity, or turn on **Edit layout** to drag sticks/buttons, tap **`+ Add button`** directly on screen, or tap any native ability zone to change its binding or remove it.

Typing a game password on a phone keyboard every launch is slow. With **Battle.net Login (Experimental)** turned on, the keyboard's row carries a yellow key while the game's password field has the keyboard: it types a password you chose to save on this device, behind Face ID or your passcode, and holding it forgets that password. It belongs to that experimental feature and is described in [Use WolkaraForever](USING_WOLKARAFOREVER.md#experimental-battlenet-login).

## Plan storage, network, and controls

Keep enough free storage for the game and updates. Use a reliable network for the first download. If a download stops, reopen the launcher and resume or repair it instead of deleting the app. The phone interface supports touch controls and can use a compatible physical keyboard or controller.

## Login is refused (`BLZ51900003`)

The game checks Battle.net's certificate against macOS's system root certificates, which
WolkaraForever supplies from the build that produced the app. Every artifact this project's
toolchain builds carries them — a device install, a simulator run, and the unsigned External JIT
`.ipa` alike — and both the packaging and the verification scripts refuse one that does not. An
app built or signed by some other route, or from a fork that removed them, carries none, and the
client then refuses every login with this code, whether the experimental Battle.net login is on
or off.

The same code appears when the game's own `WTF/Config.wtf` has no usable region and language.
When the launcher installs the game itself it writes those settings; a copy pushed from a Mac
keeps the Mac's.

To check a build, read the app's log after one attempt: `Documents/native-guest.log` carries a
line `[security] native-trusted public roots matched=N candidates=M` when the client asks for the
system roots. No such line means the build has none.

## Troubleshoot safely

Use **Settings → Diagnostics and logs** for the exact error message and for the log itself:
[Send us a log](SENDING_LOGS.md) walks through it. Do not delete the app to solve a
configuration problem. Read [Compatibility](../COMPATIBILITY.md) before relying on a
device-specific workflow.
