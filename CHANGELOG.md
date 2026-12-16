## 0.2.2

* Fix BLE coexistence with host apps using `universal_ble`: per-device streams replace global callback overrides, host GATT services are preserved, and peripheral advertising is coordinated through the new `BlePeripheralCoordinator`.
* Prefer IPv4 addresses when resolving Bonsoir/mDNS services, avoiding unusable IPv6 link-local addresses while the TCP server is IPv4-only.

## 0.2.1

* Android: migrate to built-in Kotlin. The plugin no longer applies the Kotlin Gradle Plugin, so it no longer triggers Flutter's KGP deprecation warning.
* Raise the minimum Flutter version to 3.44.0 and Dart to 3.12.0.

## 0.2.0
* Upgrade universal_ble to 3.0
* Migrate to new universal_ble APIs

## 0.1.0

* Initial release.
* Advertising and discovery of nearby peers over Wi-Fi/LAN (mDNS) and Bluetooth Low Energy.
* 1:1 connected sessions over TCP sockets or BLE GATT, with hybrid connections preferring TCP and falling back to BLE.
* Sending arbitrary bytes, files, and streams between connected peers.
* Inbound connection requests with optional PIN verification.
* Encrypted and authenticated sessions backed by the shared protocol and security layer.
* Connectionless 1:many `BroadcastChannel` datagrams over UDP multicast and BLE advertisements.
* Support for Android, iOS, macOS, Windows, and Linux.
