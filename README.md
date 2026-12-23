# MacLink

A native SwiftUI connection map for Macs on the same local network.

[Download MacLink 0.7.2 for Apple silicon](https://github.com/lucka643/MacLink/releases/download/v0.7.2/MacLink-0.7.2.dmg) · macOS 14 or later

## Connect

1. Open the disk image and drag MacLink to Applications on each Mac. The preview is ad hoc signed and isn't notarised. macOS may block it. See [Apple’s guide to opening downloaded apps](https://support.apple.com/en-nz/102445) or build from source below.
2. Update **every Mac** to 0.7 or later for training benchmarks.
3. On first open, click **Allow** beside **Local Network**. Confirm any macOS prompt, then choose **Continue**. Port information and Wi-Fi names are optional.
4. In **Nearby Macs**, compare the ID beside **This Mac** with the matching row on the other Mac. Click **Trust** on both Macs once for each pair. There's nothing to type. Leave MacLink open on each Mac. Trusted Macs reconnect automatically on launch or when the network returns.
5. Select a connected Mac to see details. Turn on **Live Speed** once in the toolbar to measure all connected pairs. Each card shows the computer name from macOS. Only trusted Macs receive that name. Hover over a link for details. The green computer represents this Mac.

## Access

Reopen **MacLink → Access…** any time. Click an **On** button to switch that feature off. **Local Network** controls discovery and automatic connections. To forget a device, open **Manage Macs** or **Nearby Macs** and choose **Forget**. Disconnect All disables automatic connections on this Mac until you turn Local Network on again. macOS may ask for system permissions again after updates.

## Reading the map

- Two online Macs sit side by side. Three form a triangle. The third side requires both neighbours to report their direct connection. Update all three to 0.7.2 and trust each pair. Dotted means unconfirmed, dashed means Wi-Fi or another network, and solid means wired. A Wi-Fi route can coexist with a physical cable.
- P1 and P2 identify the cable endpoints using the macOS USB controller mapping where available. A question mark means the port is ambiguous or unavailable. Turn on Ports & Accessories to share the port number. When connected, Macs share temporary link references and route types to reconstruct the triangle. Starting the same test from both ends still uses just one sender. Each pair sends its speed measurement to the other trusted Macs on the map.
- Live Speed starts off. Readings average the last three seconds of acknowledged data and refresh about twice per second on fast connections. Each new stream starts with a fresh average. While on, an acknowledged stream measures local transfer throughput in one direction per pair. Any mutually trusted Mac in the triangle can control those tests. Closing the initiating Mac’s connection stops its tests. It can saturate the link. Switch it off to stop sending. Up to two 1 MiB blocks already in flight may finish. This is neither an ISP speed test nor a measure of unrelated apps’ traffic. Green is at least 500 Mbps, yellow is 80–499 Mbps, red is below 80 Mbps. These are app measurements, not the rated cable speed.
- Connections shows a card for each USB-C port reported by macOS, followed by Wi-Fi. A port can show Empty, a cable, or the detected device and negotiated link rate. macOS may withhold a device name or a physical port number. On older systems MacLink falls back to available Thunderbolt information. To see another Mac’s ports, enable **Ports & Accessories** on that Mac. Wi-Fi shows Connected when the network name is private.
- Click Wi-Fi or the cable on a card to measure all links touching that Mac using the selected route. The last choice wins for shared links. No highlighted segment means the links have different settings. If the requested route is unavailable the test waits. × stops those transfers. MacLink keeps its control connection and leaves system network settings alone. A port can show a device even when the map still shows Wi-Fi. A USB link rate is the reported hardware speed. Live Speed measures actual transfers.
- One session can have multiple Macs without a fixed count limit. Each pair maintains a connection. Traffic increases as the group grows.

## Two cables

Select the other Mac and turn on **Use Both Cables** under **Link to this Mac**. This starts a wired test. Both Macs must confirm two separate USB network paths to the same trusted peer. A cable with only power or USB-C detection cannot carry a test. MacLink keeps measuring the first path while waiting for the second. With two paths it displays both readings and their sum. Switching the option off returns to one wired test. Use × to stop. This setting applies to MacLink test traffic only. It does not bond the system interfaces or speed up other apps. A shared bottleneck may limit the total.

## Training benchmark

On Apple silicon with macOS 27 or later, open **Benchmark** on one Mac. Select **This Mac** for a baseline. For a two-Mac test choose **2 Macs · 1 cable** or **2 Macs · 2 cables** and select the same partner. With three Macs and a cable on each side choose **3 Macs · Triangle**. Trust every participating pair first. Click **Run Benchmark** once. Keep the apps open. Wired tests pause Live Speed and leave it off. Use **Stop** on any participant to cancel.

Trusted wired Macs can initiate this fixed GPU test while the app is open. Turn off **Join benchmarks from trusted Macs** in Benchmark to opt out. A five-second notice precedes distributed work. The test stops at 10% battery while discharging, at critical thermal pressure, on loss of the required route, or after five minutes. It runs bundled code only, using synthetic token IDs and fresh weights. It sends activations and gradients across authenticated links. It reads no training files and retains no weights.

- The model has 234,398,720 parameters, 20 decoder layers, width 1,024, 16 query and 4 KV heads, RoPE, SwiGLU width 2,688 and a tied 16,384-token vocabulary. Each microbatch contains 1,024 prediction targets.
- A pair splits the layers 9/11. A triangle uses 6/7/7. The initiating Mac hosts the tied embedding, normalization and loss. Each stage forwards activations and returns gradients. Two cables stripe each tensor evenly. No single-cable fallback in that mode.
- **8,192** is a quick test. **32,768** measures one full update at this context length. The lead Mac times from the warm-up barrier through the last AdamW step acknowledgement. The reported tokens/s count unique prediction positions once, including transfers, gradient clipping and optimizer work. Compare the same batch size on the same lead Mac.
- This short benchmark uses Metal, half-precision weights, float gradient accumulation and activation recomputation. It excludes startup, data preparation, evaluation and checkpoint I/O. Changes in context, cooling, software and long-run optimizer state can change throughput.

## Updates

From 0.2 onward, use **MacLink → Check for Updates…**. A newer compatible release downloads, verifies, installs and relaunches the app. Trusted Macs reconnect after relaunch if automatic connection is on. The first upgrade from 0.1 requires the disk image. Public checks are manual and contact GitHub. The feed and disk image are signed with the publisher’s Sparkle key.

Starting with 0.7.2, a trusted Mac can also offer a newer publisher-signed build over an existing encrypted connection. Choose **Install and Relaunch** to accept, or **Later** to defer. Use **Check for Updates…** again while connected to see a deferred offer. Local updates require a writable copy of MacLink in Applications. The app checks the signed manifest, archive digest, bundle identity, version and code signature before replacing itself. A paired Mac cannot issue its own unsigned update.

## Sharing

MacLink advertises a stable, randomly generated public key via Bonjour on the local network. Nearby devices can see that identifier. Check the displayed IDs before trusting a Mac. The private key stays in this user’s Application Support folder. Trusted public keys and sharing preferences are saved locally. Each trusted pair uses CryptoKit key agreement and a separate TLS connection.

Trusted Macs receive model and system details, network type and link information. Port names and Wi-Fi names are optional. Wi-Fi names require Location Services on supported macOS versions. MacLink does not request coordinates.

To let trusted Macs request a Wi-Fi switch, turn on Wi-Fi Name, then choose a saved network in Access → Manage Macs. This setting ends on quit, disconnect, or a change to the trust list. Switching may disconnect this Mac. MacLink sends no Wi-Fi passwords.

## Build

Use full Xcode with the macOS 27 SDK and an arm64 Python 3.11 environment for the build only. The worker links the C++ library in the MLX wheels. End users do not need Python. SwiftPM downloads the pinned Sparkle framework for updates.

```sh
python3.11 -m pip install --target .build/mlx --no-deps mlx==0.33.0 mlx-metal==0.33.0
./script/build_and_run.sh --verify
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test
```

For the opt-in Metal test, set `MACLINK_BENCH_TEST="$PWD/dist/MacLink.app/Contents/Helpers/LinkBench"` when running the tests. This uses real MLX workers over simulated USB routes on one Mac. For Bonjour integration tests, add `MACLINK_BONJOUR_TEST=1` before the test command. The 3- and 10-node tests use separate local peers with synthetic metadata. Physical multi-Mac links and live Wi-Fi switching require separate hardware tests.

For a local disk image, run `./script/build_and_run.sh --package`, install dmgbuild 2.0.0 in a virtual environment and run `dmgbuild -s script/dmg.py MacLink dist/MacLink-0.7.2.dmg`.

For a release, increment the bundle build and marketing version in Info.plist, then run `script/release.sh` with dmgbuild on PATH and the original signing key in Keychain. Publish the generated disk image and signed appcast.xml together on the corresponding GitHub release.
