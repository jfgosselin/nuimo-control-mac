# Nuimo Control for Mac

A menu bar app that puts the Senic Nuimo Control back to work on a Mac. Turn it, press it, swipe it or wave over it, and choose what each gesture does by clicking a drawing of the Nuimo.

![The Settings window: a drawing of the Nuimo with a label on each part](docs/settings.png)

**This is a fork of [NuimoBar](https://github.com/jeanmichel-png/nuimobar) by [Jean-Michel Massey](https://github.com/jeanmichel-png)**, who wrote the original app and most of the code here. It is used under the MIT licence. Neither project is affiliated with Senic.

## What it does

- **Gestures:** turning the ring, press and long press, swipes, edge taps and holds, waves, and raising or lowering a hand above the Nuimo.
- **Actions:** volume, play/pause and track keys, Mission Control, switching Spaces, any keystroke, scrolling, shell commands, Shortcuts, a focus timer, and joining the next meeting.
- **Different actions per app:** add an app with **+** and its settings apply while it is in front.
- **On-screen display:** a glass panel on the Mac shows the Nuimo's lights and names the action.
- **Notifications:** show an emoji on the Nuimo when a chosen app notifies you.

### What this version adds to NuimoBar

- Settings built around a drawing of the Nuimo
- The on-screen display
- Keep Dial Awake, with a pause when nobody is there
- Hover and waves on by default, with a switch in the menu
- Fixes: switching Spaces, the Accessibility prompt, and which meeting links may be opened
- Tests

## How it works

![How a gesture becomes an action](docs/how-it-works.svg)

`NuimoDevice` receives what the Nuimo sends over Bluetooth. `Controller` looks up the action for the app in front, runs it, and shows the result on the Nuimo and on the Mac. If an app has no action of its own for a gesture, the one for all apps is used.

## Install

You need:

- macOS 14 or later. The glass panel needs macOS 26; older versions get a blurred one.
- Apple's Command Line Tools or Xcode
- A Nuimo Control. Tested on hardware 1.3 with firmware 2.5.0.

```bash
git clone https://github.com/jfgosselin/nuimo-control-mac.git
cd nuimo-control-mac/app
./build.sh --run
```

macOS then asks for some permissions:

| Permission | Why |
|---|---|
| Bluetooth | To talk to the Nuimo |
| Accessibility | To send media keys, keystrokes and scrolling, and to notice notifications |
| Calendar (optional) | For the meeting countdown |

Do not pair the Nuimo in System Settings. Press it to wake it and the app finds it.

`build.sh` signs the app with your first "Apple Development" certificate. Without one, macOS asks for the permissions again after every build.

## Using it

Choose **Settings…** in the menu bar, then click a part of the Nuimo or its label.

### Hover and waves

The Nuimo has its own switch for its hover sensor, and the Mac cannot operate it:

- Hold the **top edge** for half a second until one light appears. Holding it again turns the sensor off.
- The sensor also turns itself off about a minute after it last saw a hand.

**Hover and Waves** in the menu only decides whether the app listens.

A **quick wave** is a hand that dips in and out in under a third of a second without going left or right.

### Battery

The Nuimo turns its dial off after about 3 minutes without use, and turning it does not wake it. **Keep Dial Awake** prevents that, but uses more battery. It stops while the Mac's screen is off, and after 5 minutes without anyone using the Mac or the Nuimo. If the dial has gone to sleep, touch or press the Nuimo.

Each change of the battery level is saved in `~/Library/Logs/NuimoBar/battery.csv`.

### Drawing on the Nuimo from a script

```bash
./led.sh emoji 🔥 3     # show an emoji for 3 seconds
./led.sh flash 5        # flash every light five times
./led.sh off
```

## If something does not work

| Problem | Try |
|---|---|
| Media keys, Spaces or keystrokes do nothing | Allow the app under **System Settings → Privacy & Security → Accessibility** |
| Edge taps stop working | This is a fault in the Nuimo. Press it firmly once, wait two seconds, then swipe across it |
| Tapping the top edge does nothing | Firmware 2.5.0 does not report that tap |
| **Calibrate Hover Sensor…** is greyed out | Restart the Mac. It may remember the Nuimo's features from before a firmware update |

## Safety

This app can press keys and run commands, so:

- It trusts the first Nuimo it connects to, remembers it and ignores any other. Set it up where no one else has a Nuimo switched on. Choose **Use Another Nuimo…** in the menu to change it. The Nuimo has no Bluetooth pairing, so this is a check of the device's identity, not strong protection.
- **Join next meeting** only opens links to known meeting services, from your own events or invites you accepted.

## Privacy

The app makes no network requests of its own. Settings are kept in `~/Library/Application Support/NuimoBar/config.json`. Logs are kept in `~/Library/Logs/NuimoBar`; they hold sensor readings, gestures and the names of apps that send notifications, but not the notification text.

## Development

```bash
cd app
swift test    # no Nuimo needed
```

The code is in `app/Sources/NuimoBar`. There are no dependencies. The diagram's source is [docs/how-it-works.architecture.json](docs/how-it-works.architecture.json).

Mission Control actions use a private macOS call and may stop working in a future version of macOS.

## Licence

MIT. See [LICENSE](LICENSE) and [THIRD_PARTY.md](THIRD_PARTY.md).
