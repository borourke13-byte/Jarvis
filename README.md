# Jarvis

One app for iPad, iPhone and Mac that shows and controls the house at a glance.
It is built for one household and is not published on the App Store.

Jarvis never talks to devices directly. Everything goes through the Home
Assistant hub, which holds every device connection. The app keeps one live
connection to the hub and updates the board the moment anything changes.

## What's in version 0.1

- The glance board with all twelve areas, in the dark look from the approved mockups.
- A full screen behind each tile:
  - House: the house in 3D, floor by floor. Rooms glow when their lights are on; tap a device to use it.
  - Climate: temperature up and down, modes and comfort settings.
  - TVs and Sonos: power, play and pause, volume, inputs.
  - Lights and switches: on and off, and brightness where a light supports it.
  - Family calendar: the next two weeks, view only.
  - Family: a map and who is home.
  - Weather: the hub's built-in forecast, if it has one.
  - Cameras: pictures that refresh.
  - Security: one tap to arm. Disarming always needs the PIN.
- Areas the hub can't reach yet say so. They never show made-up data.
- A banner when the hub can't be reached, saying how long ago it last heard from the hub.
- A box at the bottom to type a request. Until Claude is attached in stage three, the hub's own assistant answers it.
- An option to keep the screen on, for a docked iPad.

Voice, Claude, news and the remaining device connections come later.

## Building it

You need Xcode 16 or later on the Mac.

1. Open `Jarvis.xcodeproj` in Xcode.
2. Select the Jarvis project at the top of the left sidebar, then the Jarvis target. Under Signing & Capabilities, choose your team.
3. Choose a device at the top of the window (your iPad, iPhone, or My Mac) and press Run.

## Connecting to the hub

The first time it opens, Jarvis asks for two things:

- **Hub address.** Default: `http://homeassistant.local`.
- **Access token.** In the hub, click your name at the bottom left and open the Security tab. Under Long-lived access tokens, choose Create token. Copy the token and paste it into Jarvis. It is stored in the device's Keychain and nowhere else.

For now the hub can only be reached on the home Wi-Fi, and the MacBook running it has to be awake.

## How the code is laid out

- `Jarvis/Hub`: the connection to Home Assistant (its [WebSocket API](https://developers.home-assistant.io/docs/api/websocket)), and the settings and Keychain storage.
- `Jarvis/House`: the 3D house. `HousePlan.json` is exported from the mockup Brian drew his rooms in.
- `Jarvis/UI`: the board, its tiles, and the screen behind each tile.
- `Support/Info.plist`: permission to use the local network, which reaching `homeassistant.local` requires.
