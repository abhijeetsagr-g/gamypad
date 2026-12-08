# Gamypad

**Turn your Android device into a wireless game controller for Linux.**

Gamypad lets you use your Android device as an Xbox 360-compatible controller on your Linux desktop. It communicates over your local network and creates a virtual gamepad using Linux's `uinput` interface.

<p align="center">
  <img src="https://img.shields.io/badge/Flutter-3.47.9-blue?logo=flutter" alt="Flutter">
  <img src="https://img.shields.io/badge/Dart-supported-blue?logo=dart" alt="Dart">
  <img src="https://img.shields.io/badge/Linux-x86__64%20%7C%20ARM64-black?logo=linux" alt="Linux">
  <img src="https://img.shields.io/badge/Android-8.0%2B-green?logo=android" alt="Android">
  <img src="https://img.shields.io/badge/License-MIT-yellow" alt="MIT License">
</p>

> [!NOTE]
> Gamypad is currently in beta. Some features, including real-time rumble feedback, are experimental.

## Screenshots

### Linux

<!-- Add Linux screenshots here -->

### Android

<!-- Add Android screenshots here -->

## Features

- **Xbox 360 controller emulation** — Creates a virtual Xbox 360-compatible gamepad using Linux `uinput`.
- **Wireless connection** — Communicates between your Android device and Linux PC over UDP.
- **Full controller support** — Supports the standard gamepad controls.
- **Analog sticks** — Analog input for precise movement and control.
- **QR connection** — Simplifies connecting your Android device to your PC.
- **Customisable layouts** — Edit and customise your on-screen controller layout.
- **Haptic feedback** — Provides vibration feedback through supported Android devices.
- **Digital triggers** — Supports digital trigger input.
- **Experimental real-time rumble** — Forwards force-feedback events from the PC to Android vibration.
- **Connection watchdog** — Detects lost connections and helps prevent stale controller input.

## Requirements

### Linux

- Linux distribution with `uinput` kernel module support.
- x86_64 or ARM64 architecture, depending on the downloaded release.
- GTK 3 runtime dependencies for the desktop application.
- Permission to access `/dev/uinput`.

### Android

- Android 8.0 (API 26) or newer.
- Gamypad Android application installed.

### Network

- Your Android device and Linux PC must be connected to the **same local network**.
- A normal Wi-Fi network is sufficient.
- A mobile hotspot is **not required**.

## Installation

Download the appropriate release from the [GitHub Releases](https://github.com/anime-kun32/gamypad/releases) page.

Linux releases are available in several formats. Choose whichever suits your distribution and preferred installation method.

### Linux TAR.GZ (recommended)

The TAR.GZ archive includes the application bundle, `install.sh`, and `uninstall.sh`.

1. Download the archive matching your architecture:
   - `x86_64` for 64-bit Intel/AMD systems.
   - `arm64` for 64-bit ARM systems.

2. Extract the archive:

   ```bash
   mkdir gamypad-release
   tar -xzf Gamypad-*-linux-*.tar.gz -C gamypad-release
   cd gamypad-release
   ```

3. Run the installer:

   ```bash
   chmod +x install.sh
   ./install.sh
   ```

The installer configures the required `uinput` permissions, installs the application under `/opt/gamypad`, and creates a desktop application entry.

After installation, launch Gamypad from your application menu or run:

```bash
gamypad
```

### Debian / Ubuntu (.deb)

Download the `.deb` package matching your architecture and install it:

```bash
sudo apt install ./Gamypad-*-linux-*.deb
```

You must configure `uinput` permissions separately. See [Manual uinput setup](#manual-uinput-setup).

### Arch Linux (.pkg.tar.zst)

Download the Arch package matching your architecture:

```bash
sudo pacman -U Gamypad-*-linux-*.pkg.tar.zst
```

You must configure `uinput` permissions separately. See [Manual uinput setup](#manual-uinput-setup).

### AppImage

Download the x86_64 AppImage:

```bash
chmod +x Gamypad-*.AppImage
./Gamypad-*.AppImage
```

You must configure `uinput` permissions separately. See [Manual uinput setup](#manual-uinput-setup).

## Manual uinput setup

The Linux application needs permission to access `/dev/uinput` to create a virtual gamepad.

If you installed using the TAR.GZ installer, this setup is already handled for you.

For AppImage, DEB, and Arch package installations, configure it manually:

### 1. Load the uinput module

```bash
sudo modprobe uinput
```

To load it automatically at boot:

```bash
echo uinput | sudo tee /etc/modules-load.d/uinput.conf
```

### 2. Create the uinput group

```bash
getent group uinput || sudo groupadd uinput
```

### 3. Add your user to the group

```bash
sudo usermod -aG uinput "$USER"
```

### 4. Configure device permissions

Create a udev rule:

```bash
sudo tee /etc/udev/rules.d/99-uinput.rules <<'EOF'
KERNEL=="uinput", SUBSYSTEM=="misc", GROUP="uinput", MODE="0660", TAG+="uaccess"
EOF
```

Reload the rules:

```bash
sudo udevadm control --reload-rules
sudo udevadm trigger
```

Apply permissions to the current device:

```bash
sudo chown root:uinput /dev/uinput
sudo chmod 0660 /dev/uinput
```

### 5. Verify setup

```bash
ls -l /dev/uinput
lsmod | grep uinput
id
```

You should see `/dev/uinput` owned by the `uinput` group, with group read/write permissions.

**Important:** Log out and back in (or reboot) after adding yourself to the `uinput` group so your session picks up the new group membership.

## Android installation

1. Download the latest Android APK from [GitHub Releases](https://github.com/anime-kun32/gamypad/releases).
2. Install the APK on your Android device.
3. Open Gamypad.

If Android asks for permission to install applications from your browser or file manager, allow it for that installation.

## First-time setup

### 1. Start Gamypad on Linux

Launch Gamypad from your application menu or run:

```bash
gamypad
```

### 2. Open Gamypad on Android

Launch the Android application.

### 3. Connect both devices

Make sure your Android device and Linux PC are connected to the same local network.

Use the connection details or QR code displayed by the Linux application to connect from Android.

### 4. Start using your controller

Once connected, your Android device should act as a virtual Xbox 360 controller on Linux.

You can verify that the virtual controller is detected using a game or controller-testing utility on your desktop.

## Network troubleshooting

If your Android device cannot connect to your PC:

- Check that both devices are connected to the same local network.
- Check that your firewall allows the required UDP traffic.
- Check that your router does not have AP isolation or client isolation enabled.
- Verify that the IP address and port displayed by the Linux application are correct.

A mobile hotspot can be used as an **optional troubleshooting alternative** if your existing network prevents devices from communicating with each other. It is not part of the normal setup and is not required.

## Uninstallation

### TAR.GZ installation

Run the included uninstall script from the extracted release directory:

```bash
sudo ./uninstall.sh
```

### Debian / Ubuntu

```bash
sudo apt remove gamypad
```

### Arch Linux

```bash
sudo pacman -R gamypad
```

### AppImage

Delete the downloaded AppImage file.

### Manual uinput cleanup

If you configured `uinput` manually and no longer need the configuration, remove the rule and module-loading file:

```bash
sudo rm -f /etc/udev/rules.d/99-uinput.rules
sudo rm -f /etc/modules-load.d/uinput.conf
sudo udevadm control --reload-rules
sudo udevadm trigger
```

If you added your account to the `uinput` group solely for Gamypad, you can remove it:

```bash
sudo gpasswd -d "$USER" uinput
```

Log out and back in for group changes to take effect.

## License

Gamypad is licensed under the [MIT License](LICENSE).
