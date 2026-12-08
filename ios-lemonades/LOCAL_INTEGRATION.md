# Local OP9R integration

This directory imports `soooink/UniXNU-lemonades` at commit
`f980290027d51bf2ee3a6471c7f055dcc5cb0ea9` as a separate OnePlus 9R
(`lemonades`, SM8250-AC) bring-up. Upstream source notices and the
BSD-2-Clause-Patent license are retained.

## Status and scope

- Host-buildable board support, XNU build scripts, UEFI configuration, and an
  Android boot-header-v2 package configuration are present.
- **No OP9R hardware boot has been verified by this integration.**
- The current UniXNU donor profile is iPadOS 17.7.11 (`iPad7,1`, 21H461), not
  the iOS 16.7.16 profile used by `ios-sailfish`.
- Touch, GPU, Wi-Fi, audio, cellular, camera, sensors, and a complete boot to
  the home screen are not claimed.
- This is independent of the OP9R Android LineageOS/BakaSU kernel workflow.
  BakaSU cannot run inside XNU.

## Builds

- `.github/workflows/build-ios-lemonades-xnu.yml` builds XNU and runs the
  host-side test suite on macOS.
- `.github/workflows/build-ios-lemonades-firmware.yml` builds the pinned OP9R
  UEFI firmware and header-v2 boot image on Ubuntu. The local `board.toml`
  also exposes the pinned public `drivers/DarwinBoot` package to the generic
  firmware builder; the upstream private workflow normally stages it separately.
  A recorded patch also makes the generic packer honor the OP9R BootShim's
  intentional `text_offset = 0` instead of incorrectly requiring the FD address.

The workflows publish host-built artifacts only. They do not download a full
IPSW, create a userdata image, or flash a device. The CI platform seed is a
fixed synthetic value (`0x4c454d4f4e414445`), not handset calibration data.

Do not flash these experimental artifacts without a verified stock `boot_b`
backup, a working restore path, and device-specific validation. In particular,
installing an iOS/iPadOS root payload would replace `userdata` and erase
Android user data.

See `README.md` and `docs/BUILD.md` for the upstream bring-up sequence and
hardware evidence requirements.
