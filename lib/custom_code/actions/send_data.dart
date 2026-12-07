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

Future sendData(BTDeviceStruct? deviceInfo, int? data) async {
  if (deviceInfo == null) {
    print('Error: deviceInfo is null');
    return;
  }

  if (deviceInfo.id.isEmpty) {
    print('Error: deviceInfo.id is empty');
    return;
  }

  if (data == null) {
    print('Error: data is null');
    return;
  }

  final device = BluetoothDevice.fromId(deviceInfo.id);

  try {
    await device.connect(timeout: const Duration(seconds: 10));
    print('Connected');
  } catch (e) {
    print('Connect error: $e');
    return;
  }

  final services = await device.discoverServices();
  print('Services found: ${services.length}');

  final targetService = Guid("0000180f-0000-1000-8000-00805f9b34fb");
  final targetChar = Guid("00001821-0000-1000-8000-00805f9b34fb");

  for (final service in services) {
    for (final characteristic in service.characteristics) {
      final canWrite = characteristic.properties.write ||
          characteristic.properties.writeWithoutResponse;

      if (canWrite &&
          service.uuid == targetService &&
          characteristic.uuid == targetChar) {
        await characteristic.write(
          [
            (data >> 8) & 0xFF,
            data & 0xFF,
          ],
          withoutResponse: characteristic.properties.writeWithoutResponse,
        );

        print('Write success');
        return;
      }
    }
  }

  print('Matching characteristic not found');
}
