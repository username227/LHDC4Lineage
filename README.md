# LHDC4Lineage

Advanced LHDCv5 Bluetooth audio support for LineageOS.

LHDC4Lineage gives you greater control over Bluetooth audio quality when using LHDCv5-compatible headphones and earbuds. Choose the bitrate, sample rate and bit depth that work best for your equipment, or let adaptive bitrate control automatically adjust audio quality according to your connection conditions. The module offers substantially improved versatility of bitrate selection over standard LHDC implementations.

The project consists of a Magisk module and an LSPosed companion application, **LHDC Control**, which provides an easy-to-use interface for configuring LHDCv5 without requiring additional codec control applications.

## Features

- Nine selectable fixed bitrates: 256, 320, 400, 500, 600, 700, 800, 900 and 1,000 kbps.
- Adaptive bitrate control that dynamically adjusts to Bluetooth connection conditions.
- Sample rate and bit depth selection based on your device's supported audio formats.
- Live bitrate changes without manually disconnecting your headphones.
- Real-time display of the encoder-reported bitrate and current audio configuration.
- A simple, standalone control application with light and dark mode support.
- Improved compatibility with Bluetooth library layouts.

## Requirements

- LineageOS 24 (Android 17), ARM64, with native LHDCv5 support and functional Bluetooth audio routing.
- Magisk.
- LSPosed.
- LHDCv5-compatible headphones or earbuds.

## Installation

Download **both** the ZIP file and the APK file from the [Releases](https://github.com/username227/LHDC4Lineage/releases) page.

1. Remove or disable any other LHDC modification modules.
2. Install the Magisk ZIP through Magisk.
3. Install the LHDC Control APK.
4. Enable LHDC Control in LSPosed and select the recommended Bluetooth scope.
5. Reboot your device.
6. Connect your headphones using LHDCv5 and open LHDC Control.

No additional audio-policy module or codec configuration application is required on supported devices.

Starting with v0.5.2, automatic updates of the magisk module are available from within Magisk.

## Choosing your audio settings

Higher bitrates can provide improved audio quality but may be more susceptible to Bluetooth interference. LHDC4Lineage offers intermediate bitrate options so that you can find the best balance between quality and connection stability.

Adaptive mode is recommended when moving around or using your headphones in environments with significant wireless interference.

The 1,000 kbps setting requires a 96 kHz configuration. At lower sample rates, it is limited to 900 kbps.

Higher sample rates and bit depths do not necessarily improve the sound of your existing music collection. Choose the settings that sound best to you.

## Updating

- Once version 0.5.2 is installed, the magisk module can be updated from within Magisk.
- Install the new APK on top of the old APK.
- Reboot <p>
Occasionally, only one of the components requires an update. This will be stated in the release notes.

## Compatibility and safety

LHDC4Lineage has been extensively tested on the Motorola Moto G84 running LineageOS 24.

Other Android ROMs incorporating LineageOS's LHDCv5 implementation may also be compatible, although they have not yet been tested.

The Magisk module adapts the installed Bluetooth library rather than replacing it with an entire library taken from another device. It performs compatibility checks before applying modifications and rejects unsupported library configurations.

Although designed with broader device compatibility in mind, the project is still in active development. Successful operation on every LineageOS device or future Android build is not guaranteed.

If you experience problems, disable the Magisk module and LHDC Control in LSPosed, then reboot to restore normal Bluetooth operation. See [Troubleshooting and reporting issues](#troubleshooting-and-reporting-issues) for information on reporting problems with the app or with playback.

## Troubleshooting and reporting issues

If LHDC4Lineage does not work properly on your device, **please [open an issue](https://github.com/username227/LHDC4Lineage/issues/new/choose)**. Reports from additional devices and Android builds are particularly valuable in improving compatibility, even if LHDC4Lineage has never worked on your device.

Please provide diagnostic information whenever possible. This helps distinguish between native library compatibility issues, boot-time mounting problems, LSPosed configuration issues, and Bluetooth encoder problems.

### Before reporting an issue

- Verify that both the Magisk module and LHDC Control are installed.
- Ensure that LHDC Control is enabled in LSPosed, with the recommended Bluetooth scope selected.
- Confirm that LHDC Control has been granted root access.
- Ensure that no other LHDC modification modules are enabled.
- Confirm that your headphones are connected using LHDCv5, if possible.

If the problem occurs after a ROM update, please indicate whether LHDC4Lineage worked on the previous build.

### Information to include

- Device model.
- ROM and exact build version.
- Magisk, LSPosed, LHDC4Lineage and LHDC Control versions.
- Headphone or earbud model.
- Selected bitrate, sample rate and bit depth, if applicable.
- Description of the problem, expected behavior and steps to reproduce it.
- Whether the problem occurs consistently or intermittently.
- Whether disabling and re-enabling Bluetooth resolves the problem.
- Diagnostic report collected using the instructions below.

### Collecting diagnostic information

Whenever possible, reproduce the problem while playing audio and attempt to select two different fixed bitrates in LHDC Control. Collect the diagnostics immediately afterward, preferably before rebooting or toggling Bluetooth.

If the problem prevents Bluetooth audio from working altogether, simply collect the available diagnostics.

Download [lhdc-diagnostics.sh](https://raw.githubusercontent.com/username227/LHDC4Lineage/main/module/lhdc-diagnostics.sh) from the release assets (save it with that filename). (The script will be incorporated into the Magisk module for the next release.)

**Using ADB from a computer:**

Run these commands from the directory containing the downloaded script:

```sh
adb push lhdc-diagnostics.sh /data/local/tmp/
adb shell "su -c 'sh /data/local/tmp/lhdc-diagnostics.sh'" > lhdc-diagnostics.txt 2>&1
```

**Using a terminal application on Android:**

Save the script in your Downloads folder, then run:

```sh
su -c 'sh /sdcard/Download/lhdc-diagnostics.sh > /sdcard/Download/lhdc-diagnostics.txt 2>&1'
```

Attach the resulting `lhdc-diagnostics.txt` file to your GitHub issue. The script only creates a diagnostic report; it does not modify system files or Bluetooth settings.

Empty results, missing files and error messages can also provide useful diagnostic information. If the LSPosed logs are unavailable, you can obtain them through the LSPosed Manager.

Please review the output for any personal information, such as Bluetooth device addresses, before posting it publicly.

If you are unable to collect diagnostics, please report the problem anyway.

## Feedback and contributions

Testing on additional devices is especially welcome!

When reporting an issue or successful installation, please include your device model, LineageOS build and headphone model.

Suggestions, bug reports and contributions are welcome.

## License

GNU General Public License v3 or later.

LHDC4Lineage is an independent project and is not officially affiliated with LineageOS or LHDC.
