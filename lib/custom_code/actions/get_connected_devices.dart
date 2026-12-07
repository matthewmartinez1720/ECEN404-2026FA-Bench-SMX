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

import 'package:flutter_blue_plus/flutter_blue_plus.dart';

Future<List<BTDeviceStruct>> getConnectedDevices() async {
  final flutterBlue = FlutterBluePlus.instance;
  final connectedDevices = await flutterBlue.connectedDevices;
  List<BTDeviceStruct> devices = [];

  try {
    for (int i = 0; i < connectedDevices.length; i++) {
      final deviceResult = connectedDevices[i];
      final deviceState = await deviceResult.connectionState.first;

      if (deviceState == BluetoothConnectionState.connected) {
        final deviceRssi = await deviceResult.readRssi();

        devices.add(BTDeviceStruct(
          name: deviceResult.localName,
          id: deviceResult.id.toString(),
          rssi: deviceRssi,
        ));
      }
    }
  } catch (e) {
    debugPrint(e.toString());
  }

  return devices;
}
