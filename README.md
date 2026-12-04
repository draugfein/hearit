# HearIt — KDE Plasma 6 Audio Loopback Widget (Made with AI)

A lightweight KDE Plasma 6 taskbar widget that activates and deactivates audio loopback (`module-loopback` via PipeWire / PulseAudio) for any audio input device (such as an FM receiver, line-in, or microphone) to your sound output.

## Features
- **Input device picker**: Lists all your audio input devices with friendly names and port info (e.g., `AMB-1 FM-1`, `Front Microphone`, USB mics/headsets).
- **Per-input loopback toggle**: Flip the switch or click any input in the list to route it live to your speakers/headphones — supports multiple simultaneous loopbacks and a **Stop All** button.
- **Quick-toggle from the taskbar**: Middle-click the panel icon to instantly toggle your pinned/last-used input without opening the popup (or swap left-click/middle-click in widget settings).
- **Output selector**: Routes to your **Default System Output** automatically (following output switches like speakers ↔ headphones), or lets you target a specific output device.
- **Configurable latency**: Adjust loopback latency (default `20 ms`) in widget settings.

## Install
```bash
./install.sh
```
Then right-click your KDE taskbar → **Enter Edit Mode** → **Add Widgets** → search for **HearIt Audio Loopback** and drag it onto your panel.

## Uninstall
```bash
./uninstall.sh
```
