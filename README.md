# Displays

A YASB 3 widget for your monitors. Its icon shows the display layout in use. A left click opens a popup where you switch between Extended, Mirrored and one monitor alone, as Win+P does, and set each monitor's brightness and contrast. A right click swaps between two layouts you pick, such as your everyday Extended layout and one monitor for gaming.

## Requirements

- YASB 3.0 or later, on Windows 10 or 11.
- Windows PowerShell, which comes with Windows.
- For brightness and contrast: monitors that support DDC/CI, or a laptop screen. Monitors without it still get the layout tiles.

## Install

Open **YASB Addons** from YASB's tray menu, find **Displays**, and click **Install**. Or run:

```powershell
yasbc addons install avodahrwx.displays
```

Then list `avodahrwx.displays` under a slot of a bar in `config.yaml`:

```yaml
bars:
  yasb-bar:
    widgets:
      right:
        - avodahrwx.displays
        - Clock
```

## Use

- **Left click** opens the popup.
  - **Layout** has a tile for Extended, Mirrored, and each monitor alone. The lit tile is the layout in use. Click a tile to switch.
  - **Monitors** has a card for each connected monitor, with brightness and contrast sliders when the monitor supports them. With three or more monitors, each card also has a switch, so you can turn on any combination of monitors.
- **Right click** swaps between two layouts. In the popup, a small swap mark shows which two. The tooltip says where the next right click goes. If the layout in use is neither of the two, the right click goes to the first one.
- **Enter** or **Space** opens and closes the popup when the widget has keyboard focus.

With a single monitor there are no layout tiles and the right click does nothing. You can't switch off the last monitor still on.

## Pick the right click's layouts

With [Prefs](https://github.com/avodahrwx/yasb-addons-prefs) on your bar, its panel lists two Displays settings: **Right click switches between** and **and**. Each offers Extended, Mirrored, Main display only, and each connected monitor alone. **Main display only** follows whichever monitor is the main display.

Without Prefs, the right click swaps between Extended and the main display alone. If a monitor you picked isn't connected, the right click uses that pair too, and the tooltip says so.

## What happens when you switch

- Screens go dark for a moment while Windows changes the layout, as with Win+P.
- If every screen stays dark, for example after picking a monitor that's turned off, press Win+P to open Windows' display switcher, use the arrow keys to reach Extend, and press Enter. You can do this without seeing the screen, and it works without YASB.
- komorebi and GlazeWM notice the change themselves. komorebi keeps the workspaces of a monitor that turns off and restores them when it comes back; set `display_index_preferences` in `komorebi.json`, as komorebi recommends, so monitor numbers stay the same. Windows from a monitor that turns off wait on the remaining screen until it comes back.
- Sound through a monitor's speakers moves to another output when that monitor turns off.
- Windows moves windows off a monitor that turns off. To have them go back when it returns, turn on **Remember window locations based on monitor connection** in Settings > System > Display > Multiple displays.
- Mirrored with monitors of different resolutions uses a resolution both can show, so the sharper one looks softer.
- YASB closes the bar on a monitor that turns off and brings it back when the monitor returns.

## How it works

`displays.ps1` reads and switches the layout through Windows' display configuration API, the one Win+P and Settings use. The widget runs it with Windows PowerShell, with `-ExecutionPolicy Bypass` for that one run, when YASB starts, when screens change, when the popup opens, and when you switch. It makes no network calls and needs no admin rights. Brightness and contrast come from YASB itself, and the script reports each monitor's Windows display handle so the popup can put each monitor's sliders on its own card.

Each monitor is known by the maker and model code in its EDID and by its serial number, so a pick in Prefs survives moving the monitor to another port. A monitor that reports no serial number is known by its maker, model code and an id from the port it's connected to.

## More for YASB

- [YASB](https://github.com/amnweb/yasb): the status bar for Windows that these addons run on.
- [yasb-addons](https://github.com/amnweb/yasb-addons): the official collection of YASB addons.

### My Custom Themes & Addons

- [Catelier](https://github.com/avodahrwx/catelier): a Catppuccin bar for YASB 3, with its Purrlescence theme, Taboret layout and widgets for komorebi and GlazeWM. It comes with Prefs, Displays and Drives.
- [Prefs](https://github.com/avodahrwx/yasb-addons-prefs): one settings panel for your theme, layout and widgets, kept in a file that updates never touch.
- [Drives](https://github.com/avodahrwx/yasb-addons-drives): how full your drives are and how healthy each disk is.

## License

MIT
