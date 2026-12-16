# Mad Catz M.M.O. 7+ on macOS

Mad Catz only ships Windows software for the M.M.O. 7+. On a Mac the mouse
works, but its extra buttons type the digits `1` to `7`, which collide with the
keyboard's number row. This tool remaps those digits to other keys for the
mouse only, so a game can bind them separately.

No driver or kernel extension is involved. The remapping uses the per-device
`UserKeyMapping` property built into macOS (the same one `hidutil` sets).

## What the mouse sends

The mouse (USB `0738:1C02` when wired) appears as four HID interfaces: a mouse,
two keyboards and a vendor control interface. Captured with `mmo7 sniff` on the
factory profile:

| Control | Sends | After `remap` (default) |
| --- | --- | --- |
| 5D button up | key `1` | F14 |
| 5D button down | key `2` | F15 |
| 5D button left | key `3` | F16 |
| 5D button right | key `4` | F17 |
| Button 5 | key `5` | F18 |
| Button 6 | key `6` | F19 |
| Button 7 | key `7` | Mission Control |
| 5D button click | nothing seen (unconfirmed) | - |
| Forward / Back | mouse buttons 5 / 4 | unchanged |
| Thumb wheel | horizontal scroll | unchanged |
| Left / right action buttons | lock left / right click held down | unchanged |
| DPI button | vendor report `03 00 10 04 00`, handled inside the mouse | unchanged |
| Profile button | vendor report `03 00 80 04 00`, handled inside the mouse | unchanged |
| Shift mode button | no key of its own; the shifted layer repeats the normal one | unchanged |

Which of 5D click, Button 5 and Button 6 is the silent one has not been
confirmed; the table shows the most likely reading.

## Usage

```
swift build -c release

.build/release/mmo7 remap                  # 1-7 -> F14-F19, Mission Control
.build/release/mmo7 remap --keys numpad    # 1-7 -> Keypad 1-7
.build/release/mmo7 unmap                  # back to 1-7
.build/release/mmo7 sniff                  # show what each button sends
```

`remap` lasts until the mouse is unplugged or the Mac restarts. To keep it
applied, install the login agent, which reapplies it whenever the mouse
connects:

```
scripts/install.sh            # or: scripts/install.sh numpad
scripts/uninstall.sh
```

The agent logs to `~/Library/Logs/mmo7.log`.

## Input Monitoring

macOS only puts a key mapping into effect when the process responsible for
setting it has Input Monitoring permission (System Settings > Privacy &
Security > Input Monitoring). Without it nothing fails: the mapping is stored,
`hidutil property --get` shows it, and the buttons still send `1` to `7`.

- Run from a terminal, the responsible process is the terminal app, so that
  app needs the permission. The same goes for `sniff`.
- Run by the login agent, it is the installed binary, `~/.local/bin/mmo7`.
  The agent asks for the permission on first run, says so in its log, and
  applies the mapping as soon as it is granted.
- The binary is ad-hoc signed, so the grant is tied to that exact build. If
  `scripts/install.sh` installs a changed build, remove `mmo7` from the Input
  Monitoring list and add it again.

## Notes

- The F-key preset uses F14 to F19 only. macOS takes a screenshot on F13 (it
  treats it as Print Screen) and has no setting to turn that off, and F20 types
  a U+0010 (DLE) control character into text editors. Button 7 sends Apple's
  Mission Control key instead, so it shows all windows and is not available to
  bind in games.
- macOS may use F14 and F15 for display brightness. If the 5D up/down
  directions change brightness, turn those shortcuts off in System Settings >
  Keyboard > Keyboard Shortcuts > Display.
- The numpad preset avoids system shortcuts entirely, but the buttons then type
  digits in any text field.
- Because a mapping can be stored without being in effect, `remap` checks the
  mouse's keyboard filters with `hidutil dump services` instead of trusting
  the property it just set.
- The mapping matches the keys the mouse sends, so it assumes the factory
  profile. A profile that sends other keys will not be remapped.
- The 2.4GHz receiver has not been tested. The tool matches on the Mad Catz
  vendor ID, so it should apply if the receiver reports the same vendor.
