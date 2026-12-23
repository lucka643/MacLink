# MacLink

A native SwiftUI connection map for Macs on the same local network.

[Download MacLink 0.6.0 for Apple silicon](https://github.com/lucka643/MacLink/releases/download/v0.6.0/MacLink-0.6.0.dmg) · macOS 14 or later

## Connect

1. Open the disk image and drag MacLink to Applications on each Mac. The preview is ad hoc signed and isn't notarised. macOS may block it. See [Apple’s guide to opening downloaded apps](https://support.apple.com/en-nz/102445) or build from source below.
2. Update **every Mac** to 0.6 or later. Earlier versions lack dual-cable support.
3. On first open, click **Allow** beside **Local Network**. Confirm any macOS prompt, then choose **Continue**. Port information and Wi-Fi names are optional.
4. In **Nearby Macs**, compare the ID beside **This Mac** with the matching row on the other Mac. Click **Trust** on both Macs once for each pair. There's nothing to type. Leave MacLink open on each Mac. Trusted Macs reconnect automatically on launch or when the network returns.
5. Select a connected Mac to see details. Turn on **Live Speed** once in the toolbar to measure all connected pairs. Each card shows the computer name from macOS. Only trusted Macs receive that name. Hover over a link for details. The green computer represents this Mac.

## Access

Reopen **MacLink → Access…** any time. Click an **On** button to switch that feature off. **Local Network** controls discovery and automatic connections. To forget a device, open **Manage Macs** or **Nearby Macs** and choose **Forget**. Disconnect All disables automatic connections on this Mac until you turn Local Network on again. macOS may ask for system permissions again after updates.

## Reading the map

- Two online Macs sit side by side. Three form a triangle. The third side requires both neighbours to report their direct connection. Update all three to 0.6.0 and trust each pair. Dotted means unconfirmed, dashed means Wi-Fi or another network, and solid means wired. A Wi-Fi route can coexist with a physical cable.
- P1 and P2 identify the cable endpoints using the macOS USB controller mapping where available. A question mark means the port is ambiguous or unavailable. Turn on Ports & Accessories to share the port number. When connected, Macs share temporary link references and route types to reconstruct the triangle. Starting the same test from both ends still uses just one sender. Each pair sends its speed measurement to the other trusted Macs on the map.
- Live Speed starts off. Readings average the last three seconds of acknowledged data and refresh about twice per second on fast connections. Each new stream starts with a fresh average. While on, an acknowledged stream measures local transfer throughput in one direction per pair. Any mutually trusted Mac in the triangle can control those tests. Closing the initiating Mac’s connection stops its tests. It can saturate the link. Switch it off to stop sending. Up to two 1 MiB blocks already in flight may finish. This is neither an ISP speed test nor a measure of unrelated apps’ traffic. Green is at least 500 Mbps, yellow is 80–499 Mbps, red is below 80 Mbps. These are app measurements, not the rated cable speed.
- Connections shows a card for each USB-C port reported by macOS, followed by Wi-Fi. A port can show Empty, a cable, or the detected device and negotiated link rate. macOS may withhold a device name or a physical port number. On older systems MacLink falls back to available Thunderbolt information. To see another Mac’s ports, enable **Ports & Accessories** on that Mac. Wi-Fi shows Connected when the network name is private.
- Click Wi-Fi or the cable on a card to measure all links touching that Mac using the selected route. The last choice wins for shared links. No highlighted segment means the links have different settings. If the requested route is unavailable the test waits. × stops those transfers. MacLink keeps its control connection and leaves system network settings alone. A port can show a device even when the map still shows Wi-Fi. A USB link rate is the reported hardware speed. Live Speed measures actual transfers.
- One session can have multiple Macs without a fixed count limit. Each pair maintains a connection. Traffic increases as the group grows.

## Two cables

Select the other Mac and turn on **Use Both Cables** under **Link to this Mac**. This starts a wired test. Both Macs must confirm two separate USB network paths to the same trusted peer. A cable with only power or USB-C detection cannot carry a test. MacLink keeps measuring the first path while waiting for the second. With two paths it displays both readings and their sum. Switching the option off returns to one wired test. Use × to stop. This setting applies to MacLink test traffic only. It does not bond the system interfaces or speed up other apps. A shared bottleneck may limit the total.

## Updates

From 0.2 onward, use **MacLink → Check for Updates…**. A newer compatible release downloads, verifies, installs and relaunches the app. Trusted Macs reconnect after relaunch if automatic connection is on. The first upgrade from 0.1 requires the disk image. Checks are manual and contact GitHub. The feed and disk image are signed with the publisher’s Sparkle key.

## Sharing

MacLink advertises a stable, randomly generated public key via Bonjour on the local network. Nearby devices can see that identifier. Check the displayed IDs before trusting a Mac. The private key stays in this user’s Application Support folder. Trusted public keys and sharing preferences are saved locally. Each trusted pair uses CryptoKit key agreement and a separate TLS connection.

Trusted Macs receive model and system details, network type and link information. Port names and Wi-Fi names are optional. Wi-Fi names require Location Services on supported macOS versions. MacLink does not request coordinates.

To let trusted Macs request a Wi-Fi switch, turn on Wi-Fi Name, then choose a saved network in Access → Manage Macs. This setting ends on quit, disconnect, or a change to the trust list. Switching may disconnect this Mac. MacLink sends no Wi-Fi passwords. It does not pool compute or start jobs.

## Build

Use full Xcode with its macOS SDK. SwiftPM downloads the pinned Sparkle framework for updates.

```sh
./script/build_and_run.sh --verify
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test
```

For Bonjour integration tests, add `MACLINK_BONJOUR_TEST=1` before the test command. The 3- and 10-node tests use separate local peers with synthetic metadata. Physical multi-Mac links and live Wi-Fi switching require separate hardware tests.

For a local disk image, run `./script/build_and_run.sh --package`, install dmgbuild 2.0.0 in a virtual environment and run `dmgbuild -s script/dmg.py MacLink dist/MacLink-0.6.0.dmg`.

For a release, increment the bundle build and marketing version in Info.plist, then run `script/release.sh` with dmgbuild on PATH and the original signing key in Keychain. Publish the generated disk image and signed appcast.xml together on the corresponding GitHub release.
