import 'dart:async';
import 'dart:typed_data';

import 'package:universal_ble/universal_ble.dart';

import 'ble_constants.dart';

/// Coordinates shared access to the platform's single `UniversalBlePeripheral`
/// advertiser across Nearby's GATT server discovery, connectionless
/// `BroadcastChannel`s, and host-application peripheral services (such as BLE HID).
class BlePeripheralCoordinator {
  BlePeripheralCoordinator._();

  static final BlePeripheralCoordinator instance = BlePeripheralCoordinator._();

  final Set<Object> _exclusiveOwners = {};
  final Map<Object, void Function()> _activeBroadcasters = {};
  Future<void> _operation = Future.value();

  OnPeripheralWriteRequest? _externalWriteHandler;
  OnPeripheralReadRequest? _externalReadHandler;
  OnPeripheralWriteRequest? _nearbyWriteHandler;
  OnPeripheralReadRequest? _nearbyReadHandler;

  /// Optional predicate queried before opportunistic connectionless BLE
  /// broadcast ticks. Return `true` when the host application owns BLE
  /// peripheral advertising so `BroadcastChannel` skips BLE advertising ticks
  /// instead of overwriting or stopping the host's advertisement.
  FutureOr<bool> Function()? isExternalAdvertisingActive;

  /// Optional callback invoked when Nearby releases its last exclusive
  /// peripheral owner so the host application can restore its own peripheral
  /// advertising if desired.
  Future<void> Function()? resumeInterruptedAdvertising;

  /// Serializes native peripheral advertiser mutations (start/stop/ownership
  /// changes) so an opportunistic broadcast tick cannot race a GATT takeover.
  Future<T> synchronized<T>(Future<T> Function() action) {
    final completer = Completer<T>();
    final previous = _operation;
    _operation = previous.then((_) async {
      try {
        completer.complete(await action());
      } catch (error, stackTrace) {
        completer.completeError(error, stackTrace);
      }
    });
    return completer.future;
  }

  /// Registers [owner] as an active opportunistic BLE peripheral advertiser.
  /// [onRevoke] clears the owner's local advertising state when an exclusive
  /// owner takes over the radio.
  void registerActiveBroadcaster(Object owner, void Function() onRevoke) {
    _activeBroadcasters[owner] = onRevoke;
  }

  /// Unregisters [owner] once it is no longer advertising.
  void unregisterActiveBroadcaster(Object owner) {
    _activeBroadcasters.remove(owner);
  }

  /// Registers [owner] as an active exclusive BLE peripheral advertiser and
  /// revokes any opportunistic broadcast advertisements when [owner] becomes
  /// the first exclusive owner.
  ///
  /// Returns `true` when the caller transitioned from no exclusive owner to
  /// owning the radio, meaning it must also stop any remaining native
  /// advertisement (for example one owned by the host application) before
  /// starting its own.
  Future<bool> acquireExclusive(Object owner) {
    return synchronized(() async {
      final wasEmpty = _exclusiveOwners.isEmpty;
      final added = _exclusiveOwners.add(owner);
      if (!added || !wasEmpty) return false;

      final revokers = _activeBroadcasters.values.toList(growable: false);
      _activeBroadcasters.clear();
      for (final revoke in revokers) {
        try {
          revoke();
        } catch (_) {}
      }
      return true;
    });
  }

  /// Whether [owner] currently holds an exclusive BLE peripheral lease.
  bool ownsExclusive(Object owner) => _exclusiveOwners.contains(owner);

  /// Releases [owner]'s exclusive BLE peripheral lease and notifies
  /// [resumeInterruptedAdvertising] when the last internal owner releases.
  Future<void> releaseExclusive(Object owner) {
    return synchronized(() async {
      final removed = _exclusiveOwners.remove(owner);
      if (removed &&
          _exclusiveOwners.isEmpty &&
          resumeInterruptedAdvertising != null) {
        await resumeInterruptedAdvertising!();
      }
    });
  }

  /// Whether any exclusive peripheral owner (Nearby GATT server or host app)
  /// currently owns BLE peripheral advertising.
  Future<bool> isExclusiveAdvertisingActive() async {
    if (_exclusiveOwners.isNotEmpty) return true;
    final externalCheck = isExternalAdvertisingActive;
    if (externalCheck != null && await externalCheck()) return true;
    return false;
  }

  /// Registers host-application GATT read/write request handlers so Nearby can
  /// delegate non-Nearby characteristics to them while its GATT server is
  /// advertising, and restore them when Nearby stops.
  void setExternalRequestHandlers({
    OnPeripheralWriteRequest? onWrite,
    OnPeripheralReadRequest? onRead,
  }) {
    _externalWriteHandler = onWrite;
    _externalReadHandler = onRead;
    _syncRequestHandlers();
  }

  /// Installs Nearby's GATT request handlers without replacing any registered
  /// host-application handlers. Non-Nearby characteristics are delegated to the
  /// external handlers when present.
  void installNearbyRequestHandlers({
    required OnPeripheralWriteRequest onWrite,
    required OnPeripheralReadRequest onRead,
  }) {
    _nearbyWriteHandler = onWrite;
    _nearbyReadHandler = onRead;
    _syncRequestHandlers();
  }

  /// Removes Nearby's GATT request handlers and restores the host handlers.
  void clearNearbyRequestHandlers() {
    _nearbyWriteHandler = null;
    _nearbyReadHandler = null;
    _syncRequestHandlers();
  }

  void _syncRequestHandlers() {
    if (_nearbyWriteHandler == null && _externalWriteHandler == null) {
      UniversalBlePeripheral.setWriteRequestHandlers(null);
    } else if (_nearbyWriteHandler == null) {
      UniversalBlePeripheral.setWriteRequestHandlers(_externalWriteHandler);
    } else {
      UniversalBlePeripheral.setWriteRequestHandlers(_dispatchWriteRequest);
    }

    if (_nearbyReadHandler == null && _externalReadHandler == null) {
      UniversalBlePeripheral.setReadRequestHandlers(null);
    } else if (_nearbyReadHandler == null) {
      UniversalBlePeripheral.setReadRequestHandlers(_externalReadHandler);
    } else {
      UniversalBlePeripheral.setReadRequestHandlers(_dispatchReadRequest);
    }
  }

  PeripheralWriteRequestResult _dispatchWriteRequest(
    String deviceId,
    String characteristicId,
    int offset,
    Uint8List? value,
  ) {
    if (BleUuidParser.compareStrings(characteristicId, kNearbyBleTxCharUuid)) {
      final nearby = _nearbyWriteHandler;
      if (nearby != null) {
        final result = nearby(deviceId, characteristicId, offset, value);
        if (result != null) return result;
      }
    }
    final external = _externalWriteHandler;
    if (external != null) {
      final result = external(deviceId, characteristicId, offset, value);
      if (result != null) return result;
    }
    return PeripheralWriteRequestResult(status: 0);
  }

  PeripheralReadRequestResult _dispatchReadRequest(
    String deviceId,
    String characteristicId,
    int offset,
    Uint8List? value,
  ) {
    final isNearbyCharacteristic =
        BleUuidParser.compareStrings(characteristicId, kNearbyBleRxCharUuid) ||
        BleUuidParser.compareStrings(characteristicId, kNearbyBleTxCharUuid);
    if (isNearbyCharacteristic) {
      final nearby = _nearbyReadHandler;
      if (nearby != null) {
        final result = nearby(deviceId, characteristicId, offset, value);
        if (result != null) return result;
      }
    }
    final external = _externalReadHandler;
    if (external != null) {
      final result = external(deviceId, characteristicId, offset, value);
      if (result != null) return result;
    }
    return PeripheralReadRequestResult(value: Uint8List(0), status: 0);
  }

  /// Resets all coordinator leases, callbacks, and handlers (useful for tests).
  void reset() {
    _exclusiveOwners.clear();
    _activeBroadcasters.clear();
    isExternalAdvertisingActive = null;
    resumeInterruptedAdvertising = null;
    _externalWriteHandler = null;
    _externalReadHandler = null;
    _nearbyWriteHandler = null;
    _nearbyReadHandler = null;
  }
}
