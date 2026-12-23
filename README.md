# MacLink

A native SwiftUI connection map for Macs on the same local network.

[Download MacLink 0.3.1 for Apple silicon](https://github.com/lucka643/MacLink/releases/download/v0.3.1/MacLink-0.3.1.dmg) · macOS 14 or later

## Connect

1. Open the disk image and drag MacLink to Applications on each Mac. The preview is ad hoc signed and isn't notarised. macOS may block it. See [Apple’s guide to opening downloaded apps](https://support.apple.com/en-nz/102445) or build from source below.
2. On one Mac, click **+ → Create Group** and copy the group code. Allow local network access if prompted.
3. On the others, choose **Join Group** and paste that code. Allow incoming connections for MacLink if macOS prompts. Each Mac needs a network path with Bonjour discovery. A USB-C charging or monitor cable alone won't create one.
4. Select a Mac to see its details. Select a connected peer and turn on **Live Speed** in its inspector. Hover over a link for details. The green computer always represents this Mac.

## Reading the map

- The map shows the network paths from this Mac. Solid lines indicate other paths including Ethernet and bridges. Dashed lines indicate Wi-Fi or a disconnected peer. An amber warning indicates different shared Wi-Fi names. A line doesn't prove a direct physical cable.
- Live Speed starts off. While on, an acknowledged stream measures local transfer throughput from this Mac to the selected peer. It can saturate the link. Switch it off to stop sending. Up to two 1 MiB blocks already in flight may finish. This is neither an ISP speed test nor a measure of unrelated apps’ traffic. Green is at least 500 Mbps, yellow is 80–499 Mbps, red is below 80 Mbps. These are app measurements, not the rated cable speed.
- Connections shows a card for each USB-C port reported by macOS, followed by Wi-Fi. A port can show Empty, a cable, or the detected device and negotiated link rate. macOS may withhold a device name or a physical port number. On older systems MacLink falls back to available Thunderbolt information. To see another Mac’s ports, enable **Ports and accessory names** on that Mac. Wi-Fi shows Connected when the network name is private.
- Both Macs running 0.3 can move an existing Wi-Fi connection to a wired route when Bonjour finds one and the peer connects successfully. Live Speed switches off on a route change. A port can show a device even when the map still shows Wi-Fi. A USB link rate is the reported hardware speed. Live Speed measures actual transfers.
- One session can have multiple Macs without a fixed count limit. Each pair maintains a connection. Traffic increases as the group grows.

## Updates

From 0.2 onward, use **MacLink → Check for Updates…**. A newer compatible release downloads, verifies, installs and relaunches the app. Relaunching ends the current group session. The first upgrade from 0.1 requires the disk image. Checks are manual and contact GitHub. The feed and disk image are signed with the publisher’s Sparkle key.

## Sharing

Only use a code with people you trust. Members with the session code on the local network share model details, connection type and link tests over encrypted connections. Accessory names and Wi-Fi names are optional. Wi-Fi names require Location Services permission on supported versions of macOS. The app does not request coordinates. No account or cloud server is needed.

To allow a Wi-Fi switch, use **Manage Group** on the target Mac, turn on Wi-Fi name sharing and choose a saved network under **Allow remote switch to**. All group members can then ask that Mac to switch to that network. No password is sent. Switching can disconnect the Mac. Availability depends on macOS exposing the saved profile, network reachability and local permissions. Leave remote switching off unless needed.

Leaving the group or quitting disconnects this Mac. Codes are session-only. To revoke an exposed code, leave on all Macs and create a new group. This preview maps connections only. It does not pool compute or start jobs.

## Build

Use full Xcode with its macOS SDK. SwiftPM downloads the pinned Sparkle framework for updates.

```sh
./script/build_and_run.sh --verify
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test
```

For Bonjour integration tests, add `MACLINK_BONJOUR_TEST=1` before the test command. The 3- and 10-node tests use separate local peers with synthetic metadata. Physical multi-Mac links and live Wi-Fi switching require separate hardware tests.

For a local disk image, run `./script/build_and_run.sh --package`, install dmgbuild 2.0.0 in a virtual environment and run `dmgbuild -s script/dmg.py MacLink dist/MacLink-0.3.1.dmg`.

For a release, increment the bundle build and marketing version in Info.plist, then run `script/release.sh` with dmgbuild on PATH and the original signing key in Keychain. Publish the generated disk image and signed appcast.xml together on the corresponding GitHub release.
