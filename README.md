# Chipper

A small Mac desktop widget that shows what is using your computer, in plain English.

![Chipper showing what is using CPU, memory and graphics](docs/screenshot.png)

- **A plain verdict** at the top, such as "Your Mac is running fine" or
  "Memory is tight: Photos is using 13 GB".
- **CPU, memory and graphics (GPU):** overall use and the top five apps for each, plus every
  CPU core and how memory splits between CPU and GPU.
- **The last five minutes** of CPU use as a small line.
- **Click an app** to show it, or quit it from the menu bar panel.
- **Menu bar icon:** a chip with CPU use above memory use beside it. It turns orange or red when
  your Mac is struggling.
- **Idle app suggestions:** the number inside the chip is how many apps you haven't used in hours
  that are holding memory. Click it to see them. Nothing ever quits by itself.
- **Liquid Glass** look on macOS 26 and later, frosted glass on older versions.

The menu bar panel, with suggestions:

![The menu bar panel with three idle app suggestions](docs/panel.png)

There is a compact size for the desktop too:

![The compact size](docs/compact.png)

An app's many helper processes are added together under the app's own name and icon, and
system processes get readable names: `WindowServer` becomes **Screen & Windows**.

## Install

Needs macOS 13 or later and Apple's free command line tools (`xcode-select --install`).

```bash
./build.sh
```

```bash
cp -R build/Chipper.app /Applications/
```

```bash
open /Applications/Chipper.app
```

## Use

- **Move it:** drag it from anywhere. It remembers where you put it.
- **It stays on the desktop:** app windows and full-screen apps always cover it.
- **Check it from anywhere:** click the icon in the menu bar. Click elsewhere to close.
- **Show or quit an app:** click it. Quitting is only offered in the menu bar panel, which asks
  first. It never forces an app to close, so the app can still ask about unsaved work.
- **See the details:** hover over an app, a core, a line or the macOS row.
- **Options:** right-click the widget or the menu bar icon for compact size, numbers in the menu
  bar, open at login, Activity Monitor and quit.

## Idle app suggestions

After two hours without use, an app holding at least 300 MB may be suggested in the menu bar
panel, and the number in the chip goes up. You can show it, quit it, dismiss it for four hours
(**Not Now**), or stop suggestions for it (**Never**). Change the time, turn suggestions off or undo
a Never under **Idle App Suggestions** in the right-click menu.

An app counts as in use if it is in front, if you can see a fifth or more of one of its windows,
if it is keeping the Mac awake (playing media, on a call), or if it is doing steady background
work. Time asleep doesn't count, and the clock starts when Chipper opens. Mail, chat, calling,
calendar, terminal and virtual machine apps are never suggested; the list is `keepOpen` in
[Sources/IdleTracker.swift](Sources/IdleTracker.swift).

Chipper can't know everything, such as a slow download, so check before you quit an app.

## Reading the numbers

- Readings refresh every 5 seconds and come from macOS itself. Totals are usually higher than
  a single line in Activity Monitor because helpers are combined.
- "Overall" CPU is out of the whole Mac: 100% means every core is busy. For single apps,
  100% means one core, as in Activity Monitor, so an app can go above 100%.
- The verdict uses macOS's own memory pressure and heat readings, and warns about CPU only
  after about 15 seconds above 85%. High memory use alone is normal and isn't flagged.
- GPU memory is the total the graphics driver reports as in use. CPU memory is everything
  else in use. Macs with Apple chips share one pool of memory between the two. macOS doesn't
  offer GPU memory per app without administrator access, so apps show GPU use instead.
- All users logged in to the Mac are counted. Apps open in another account can't be quit from yours.
- "macOS and background helpers" is everything you didn't open yourself, including Chipper.
  Web pages whose app macOS won't reveal are counted there too.

## Add or change a name

Edit the `friendlyNames` list (or `friendlyTools`, for things that should count as apps) in [Sources/FriendlyNames.swift](Sources/FriendlyNames.swift),
then run `./build.sh` again:

```swift
"photoanalysisd": ("Photo Analysis", "photo.stack"),
```

The second value is the name of an [SF Symbol](https://developer.apple.com/sf-symbols/) icon.

## Why it isn't a Notification Center widget

Apple's widgets run in a sandbox that can't see what other apps are using, and macOS
limits how often they refresh. Chipper is a small app that looks like a widget instead.

## Privacy

Nothing leaves your Mac. Chipper makes no network connections and needs no special permissions.

## Development

`./test.sh` runs the tests. `build/Chipper.app/Contents/MacOS/Chipper --print` prints one
reading as text, and `--demo` (with `--compact` for the small size) shows sample data, as in
the screenshots.

## License

[MIT](LICENSE)
