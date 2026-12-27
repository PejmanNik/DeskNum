<p align="center">
  <img src="./logo.png" alt="DeskNum logo" width="200">
</p>

<h1 align="center">DeskNum</h1>

<p align="center">
  <b>Jump to any macOS Space, or send a window there, with one shortcut.</b>
</p>

DeskNum gives each Space a fixed number or letter and shows the current one in
the menu bar. Press `Option` + `3` to go to Space 3. Add `Shift` to take the
focused window with you. If Space 3 does not exist yet, DeskNum creates it.

- **Up to 36 Spaces**: `1`-`9`, `0`, then `a`-`z`.
- **Numbers that stay**: a Space keeps its number when you reorder Spaces or restart.
- **Spaces on demand**: moving a window creates the Space it needs, and removes
  the one it leaves empty.
- **Overview in the menu**: click the icon to see every Space with its apps, and
  click a Space to go there.

## Install

Needs macOS 27 on Apple silicon.

### Build from source (recommended)

Needs the Xcode command line tools.

1. In the project folder, run:

   ```sh
   ./build.sh install
   ```

   This builds DeskNum, puts it in `/Applications`, and starts it.
2. Allow DeskNum in **System Settings > Privacy & Security**. The list's name depends on your macOS version:
   - macOS 27.3 and later: **System & App Protection Override**
   - macOS 27.0 to 27.2: **Device Control and Data Access**
3. Optional: turn on **Start at Login** in the DeskNum menu.

To get a disk image instead, run `./build.sh dmg`, open `build/DeskNum.dmg`, and
drag DeskNum to Applications.

### Download

You can also download `DeskNum.pkg` from the [latest release](../../releases/latest).
The installer is **not signed or notarized through the Apple Developer Program**, so
macOS blocks it the first time you open it. That is why building from source is
the suggested way. To use the download anyway:

1. Quit DeskNum if you are updating.
2. Open `DeskNum.pkg`, and close the warning.
3. Go to **System Settings > Privacy & Security** and click **Open Anyway**.
4. Follow the installer, then open DeskNum from Applications.
5. Allow DeskNum in **System Settings > Privacy & Security**. The list's name depends on your macOS version:
   - macOS 27.3 and later: **System & App Protection Override**
   - macOS 27.0 to 27.2: **Device Control and Data Access**
   - macOS 26 and earlier: **Accessibility**

## Shortcuts

| Keys | Action |
|------|--------|
| `Option` + `0`-`9`, `a`-`z` | Go to that Space |
| `Option` + `Shift` + `0`-`9`, `a`-`z` | Move the focused window to that Space and go with it. Creates the Space if needed |

- Keys are physical positions on a US (ANSI) keyboard. Digits also work on the
  number pad.
- The go-to keys are taken only for Spaces that exist, so other `Option`
  characters still type. The move keys are always taken, because they can create
  a Space.

## Configuration

Choose **Config…** in the menu to open `~/.config/desknum/config` in your default
text editor. Changes apply when you save, and the menu lists any lines with
mistakes. These are the defaults:

```ini
# * is the number or letter of the Space.
# Modifiers: option, shift, ctrl, cmd
switch = option + *
move = option + shift + *

# After a window moves, go to its new Space with it.
follow = yes

# Remove a Space after its last window moves away.
remove-empty = yes
```

## How it behaves

**Numbering.** Numbers belong to DeskNum and do not depend on the order in Mission
Control. Moving a window to `7` creates one Space with the number 7, even when you
have only three. A Space that you add yourself gets the lowest free number,
starting from 1. `0` comes after `9`, as on the keyboard. Fullscreen apps get a number too.

**Creating Spaces.** Mission Control opens for a moment when DeskNum creates a
Space. macOS has no other way.

**Removing Spaces.** `remove-empty` acts only on the Space that a window just left
with a move shortcut. The first desktop, fullscreen Spaces, and Spaces with
minimized or hidden windows stay. With `follow = no`, the Space is removed when
you leave it.

**Fullscreen.** Windows cannot move into or out of a fullscreen Space. DeskNum
beeps if you try.

## Development

```sh
./build.sh        # build build/DeskNum.app
./build.sh test   # run the logic tests
./build.sh pkg    # build build/DeskNum.pkg
```

Releases are signed with a self-signed certificate, so that macOS keeps the
Accessibility permission when people update. Create it once:

```sh
mkdir -m 700 ~/desknum-signing && cd ~/desknum-signing
/usr/bin/openssl req -x509 -newkey rsa:2048 -sha256 -days 3650 -nodes \
  -subj "/CN=DeskNum Release" -keyout key.pem -out cert.pem \
  -addext "basicConstraints=critical,CA:false" \
  -addext "keyUsage=critical,digitalSignature" \
  -addext "extendedKeyUsage=critical,codeSigning"
/usr/bin/openssl pkcs12 -export -inkey key.pem -in cert.pem -out desknum.p12
rm key.pem
```

The second command asks you to choose a password:

```sh
base64 -i desknum.p12 | gh secret set SIGNING_P12 --repo PejmanNik/DeskNum
gh secret set SIGNING_PASSWORD --repo PejmanNik/DeskNum
```

## Uninstall

Quit DeskNum, then delete `/Applications/DeskNum.app` and `~/.config/desknum`.
