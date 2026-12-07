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

StreamSubscription<List<int>>? _batterySubscription;

Future receiveBattery(BTDeviceStruct deviceInfo) async {
  try {
    final device = BluetoothDevice.fromId(deviceInfo.id);

    // Cancel previous battery listener
    await _batterySubscription?.cancel();
    _batterySubscription = null;

    FFAppState().update(() {
      FFAppState().batteryPercentage = -1;
    });

    final services = await device.discoverServices();

    for (final service in services) {
      if (service.uuid == Guid('0000180f-0000-1000-8000-00805f9b34fb')) {
        for (final characteristic in service.characteristics) {
          if (characteristic.uuid ==
              Guid('9378712c-f1e9-48ee-8ab6-93dad310e0c0')) {
            // Listen for battery updates
            _batterySubscription = characteristic.value.listen((bytes) {
              if (bytes.length == 1 && bytes[0] >= 0 && bytes[0] <= 100) {
                FFAppState().update(() {
                  FFAppState().batteryPercentage = bytes[0];
                });
              }
            });

            await characteristic.setNotifyValue(true);

            // Read initial battery level if supported
            if (characteristic.properties.read) {
              try {
                final bytes = await characteristic.read();

                if (bytes.length == 1 && bytes[0] >= 0 && bytes[0] <= 100) {
                  FFAppState().update(() {
                    FFAppState().batteryPercentage = bytes[0];
                  });
                }
              } catch (_) {}
            }

            return;
          }
        }
      }
    }
  } catch (e) {
    await _batterySubscription?.cancel();
    _batterySubscription = null;

    FFAppState().update(() {
      FFAppState().batteryPercentage = -1;
    });
  }
}
