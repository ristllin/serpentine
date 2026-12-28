# Serpentine

A free, native Mac app for Razer mice, keyboards and Seiren microphones. Change lighting, buttons, sensitivity and sound settings, see them on a live picture of your device, and save them as profiles.

It has no account and no telemetry, makes no network connections, and installs no driver or kernel extension.

![Serpentine showing a mouse's lighting settings](docs/images/window.png)

Serpentine isn't affiliated with or endorsed by Razer. Razer and its product names are trademarks of Razer Inc.

## What it does

- **Lighting:** static, spectrum, wave, breathing, reactive, ripple and starlight effects, with colours, speed and brightness for each light. Devices store these themselves, so they stay when the app is closed.
- **Key colours:** paint single keys by clicking or dragging over a picture of the keyboard. Keyboards don't store these, so Serpentine puts them back when the keyboard reconnects.
- **Buttons and keys:** give mouse buttons and keyboard keys another job, such as a shortcut, a media key or a different click. Mice also get a second layer with Hypershift. One switch swaps Option and Command for a Mac layout.
- **Mouse:** DPI and DPI stages, polling rate, wheel modes, lift-off distance, sleep timer, low-power level and battery.
- **Microphone:** level, mute, high-pass filter, limiter, sample rate, level meter, headphone volume and hearing yourself.
- **Profiles:** save a whole setup, switch from the menu bar, switch automatically with the app you're using, and share profiles as files.
- **Rest:** turn lights off when the display sleeps or you step away.

| Buttons | Key colours |
| --- | --- |
| ![Mouse button settings](docs/images/buttons.png) | ![A keyboard with single keys to colour](docs/images/keys.png) |

## Install

You need macOS 14 or later.

### Download

1. Get `Serpentine.zip` from the [latest release](https://github.com/ristllin/serpentine/releases/latest) and open it. The release notes list its SHA-256 checksum.
2. Drag Serpentine to your Applications folder and open it.
3. macOS blocks it the first time, because the app isn't notarized by Apple. Open **System Settings → Privacy & Security**, scroll down and click **Open Anyway**. On macOS 14 you can also right-click the app and choose **Open**.

### Build it yourself

An app you build on your own Mac opens without that warning. You need version 16 or later of Apple's Command Line Tools (`xcode-select --install`).

```sh
git clone https://github.com/ristllin/serpentine.git
cd serpentine
./scripts/install.sh
```

### Remove

Quit Serpentine and drag it to the Bin. Its settings are in `~/Library/Application Support/Serpentine`.

macOS asks for microphone access only if you start the level meter. Nothing is recorded.

## Supported devices

| Device | Status |
| --- | --- |
| Basilisk V3 Pro, by cable | Tested on a real device (firmware 1.01) |
| Basilisk V3 Pro, by wireless receiver | Tested on a real device: reading, waking from sleep, and changing brightness, DPI, polling rate, sleep timer and lift-off |
| BlackWidow V3 | Tested on a real device (firmware 1.02) |
| Seiren V2 Pro | Tested on a real device (firmware 10.16) |
| Other mice and keyboards in the [device table](Sources/RazerKit/CatalogData.swift) | Not tested. Serpentine offers what the device reports and what is known for its model |
| A newer device that isn't in the table | Not tested. Serpentine asks it what it supports and offers only that |

"Tested" means that each setting was sent to the device and, wherever the device can report it, read back and compared.

Many older models get brightness control only, because they use lighting commands that Serpentine doesn't have. If your device is missing something, please [open an issue](https://github.com/ristllin/serpentine/issues) with the output of `serpentine-cli doctor` and `serpentine-cli info`.

### Limits

- Settings need a USB connection: a cable, or Razer's wireless receiver. Serpentine can't change them over Bluetooth.
- A wireless mouse or keyboard can't answer while it's asleep. Serpentine waits, then reads its settings and sends your changes once it wakes. Of the devices with a receiver, only the Basilisk V3 Pro has been tried.
- Remapping keyboard keys is limited to the BlackWidow V3 with a US layout. On mice other than the Basilisk V3 Pro, only the standard buttons can be remapped, because the factory jobs of the others aren't known.
- The Seiren V2 Pro's light can't be changed. No command for it is known.
- Macros, polling rates above 1000 Hz, and lighting on headsets, laptops and most mouse mats aren't supported.

## Command line

The app contains a command-line tool:

```sh
alias serpentine-cli=/Applications/Serpentine.app/Contents/MacOS/serpentine-cli
serpentine-cli info                          # current settings
serpentine-cli effect 024E static 44D62C     # device, effect, colour
serpentine-cli mic 0542 highpass on
serpentine-cli help                          # everything else
```

Add `--simulate` to try a command without hardware.

## If a device doesn't show up

Run `serpentine-cli doctor`. A USB 3 hub is really two hubs in one, and mice, keyboards and microphones use only the USB 2 half. If that half doesn't connect, a display can keep working through the hub while everything else is invisible. Unplug the hub from the Mac, turn the plug over and reconnect it. If that doesn't help, try another hub or cable.

A cable that only charges can also be the cause. Try the one that came with the device.

## How it works

Settings travel as small reports over USB's control channel. Serpentine doesn't take over the device, so typing, pointing and recording carry on as usual and macOS doesn't ask for Input Monitoring.

| Folder | Contents |
| --- | --- |
| `Sources/CUSB` | USB access, in C |
| `Sources/RazerKit` | Protocol, device table, profiles, sound and a device simulator |
| `Sources/SerpentineApp` | The app |
| `Sources/SerpentineCLI` | The command-line tool |

```sh
./scripts/swift.sh test       # run the tests; no hardware needed
./scripts/build-app.sh        # make dist/Serpentine.app
```

`scripts/swift.sh` is `swift` with a workaround for Command Line Tools installs that contain outdated package files.

## Contributing

Bug reports and pull requests are welcome. Reports from devices marked "not tested" are especially useful. Please keep these rules, which protect people's hardware:

- Send only commands whose meaning is known.
- Find out what an unfamiliar device supports with commands that only read.
- Read a setting back after writing it, if the device allows it.

## Credits

- Device table: [UnSynapsed](https://github.com/remesis/UnSynapsed) (MIT), from commit `0230ad3`. See `third_party/`.
- Protocol research: [OpenRazer](https://github.com/openrazer/openrazer), [OpenSynapse](https://github.com/A1mAssist/OpenSynapse) and UnSynapsed. Serpentine's code was written separately.

## License

[MIT](LICENSE)
