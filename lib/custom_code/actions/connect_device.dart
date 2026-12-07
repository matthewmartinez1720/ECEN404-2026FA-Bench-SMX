// Automatic FlutterFlow imports
import '/backend/backend.dart';
import '/backend/schema/structs/index.dart';
import '/flutter_flow/ff_builtin_enums.dart';
import '/flutter_flow/flutter_flow_theme.dart';
import '/flutter_flow/flutter_flow_util.dart';
import 'index.dart'; // Imports other custom actions
import '/flutter_flow/custom_functions.dart'; // Imports custom functions
import 'package:flutter/material.dart' hide RepeatMode;
// Begin custom action code
// DO NOT REMOVE OR MODIFY THE CODE ABOVE!

import 'dart:async';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';

// Keep only one connection-state listener active.
StreamSubscription<BluetoothConnectionState>? _connectionStateSubscription;

Future<bool> connectDevice(BTDeviceStruct deviceInfo) async {
  final device = BluetoothDevice.fromId(
    deviceInfo.id,
    localName: deviceInfo.name,
  );

  var hasWriteCharacteristic = false;

  try {
    // Remove the previous connection-state listener.
    await _connectionStateSubscription?.cancel();
    _connectionStateSubscription = null;

    await device.connect();

    final services = await device.discoverServices();

    for (BluetoothService service in services) {
      for (BluetoothCharacteristic characteristic in service.characteristics) {
        final isWrite = characteristic.properties.write;

        if (isWrite) {
          debugPrint(
            "Found write characteristic: ${characteristic.uuid}, ${characteristic.properties}",
          );
          hasWriteCharacteristic = true;
        }
      }
    }

    // Automatically monitor Bluetooth connection changes.
    _connectionStateSubscription = device.connectionState.listen((state) {
      if (state == BluetoothConnectionState.disconnected) {
        FFAppState().update(() {
          FFAppState().statusText = "Disconnected";
        });

        debugPrint("ESP32 disconnected automatically");
      }

      if (state == BluetoothConnectionState.connected) {
        FFAppState().update(() {
          FFAppState().statusText = "Connected";
        });

        debugPrint("ESP32 connected");
      }
    });

    FFAppState().update(() {
      FFAppState().statusText = "Connected";
    });
  } catch (e) {
    debugPrint(e.toString());

    FFAppState().update(() {
      FFAppState().statusText = "Disconnected";
    });

    return false;
  }

  return hasWriteCharacteristic;
}
