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

// Prevent multiple receiveData calls from creating duplicate listeners.
StreamSubscription<List<int>>? _benchSmxSubscription;

Future<String?> receiveData(BTDeviceStruct deviceInfo) async {
  try {
    final device = BluetoothDevice.fromId(deviceInfo.id);

    // Cancel the previous listener before installing another.
    await _benchSmxSubscription?.cancel();
    _benchSmxSubscription = null;

    final services = await device.discoverServices();

    final targetService = Guid("0000180f-0000-1000-8000-00805f9b34fb");
    final targetChar = Guid("00001820-0000-1000-8000-00805f9b34fb");

    for (BluetoothService service in services) {
      if (service.uuid == targetService) {
        for (BluetoothCharacteristic characteristic
            in service.characteristics) {
          if (characteristic.uuid == targetChar &&
              (characteristic.properties.notify ||
                  characteristic.properties.indicate)) {
            debugPrint("Setting up ESP32 BLE listener...");

            List<int> completeData = [];
            int expectedChunks = 0;
            int nextChunkIndex = 0;

            // Set up listener BEFORE enabling notifications.
            _benchSmxSubscription = characteristic.value.listen((bytes) {
              if (bytes.length < 2) return;

              final int chunkIndex = bytes[0];
              final int totalChunks = bytes[1];

              debugPrint("BLE chunk ${chunkIndex + 1}/$totalChunks, "
                  "received ${bytes.length} bytes");

              if (totalChunks == 0) {
                debugPrint("Invalid chunk count");
                return;
              }

              // A chunk with index 0 begins a new capture.
              if (chunkIndex == 0) {
                completeData.clear();
                expectedChunks = totalChunks;
                nextChunkIndex = 0;
              }

              // Reject unexpected or missing chunks.
              if (chunkIndex != nextChunkIndex ||
                  totalChunks != expectedChunks) {
                debugPrint("Unexpected chunk: $chunkIndex, "
                    "expected: $nextChunkIndex");

                completeData.clear();
                expectedChunks = 0;
                nextChunkIndex = 0;
                return;
              }

              // Remove the two-byte BLE chunk header.
              final cleanBytes = bytes.sublist(2);

              completeData.addAll(cleanBytes);
              nextChunkIndex++;

              debugPrint("Buffered ${completeData.length} bytes");

              // Wait for the last chunk.
              if (nextChunkIndex < expectedChunks) {
                return;
              }

              final capturedBytes = List<int>.from(completeData);

              debugPrint("Complete capture: ${capturedBytes.length} bytes");

              final bits = <int>[];

              for (final b in capturedBytes) {
                for (int i = 7; i >= 0; i--) {
                  bits.add((b >> i) & 1);
                }
              }

              FFAppState().update(() {
                FFAppState().receivedBytes = capturedBytes;
                FFAppState().waveformBits = bits;

                FFAppState().stopButton = false;

                FFAppState().logMessages.add(
                      "RX: ${capturedBytes.join(' ')}",
                    );

                // Save the waveform only after the full BLE capture arrives.
                FFAppState().waveformHistory.insert(
                      0,
                      WaveformCaptureStruct(
                        protocol: FFAppState().protocolByte.toString(),
                        bits: List<int>.from(bits),
                      ),
                    );
              });

              // Prepare for next capture.
              completeData.clear();
              expectedChunks = 0;
              nextChunkIndex = 0;
            });

            await characteristic.setNotifyValue(true);

            debugPrint("Listening for ESP32 BLE data...");

            return "Connected successfully";
          }
        }
      }
    }

    debugPrint("TX characteristic not found");
    return null;
  } catch (e) {
    debugPrint("Receive error: $e");
    return null;
  }
}
