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

import 'dart:convert';
import 'package:share_plus/share_plus.dart';

Future dataExport(
  String protocol,
  int sampleRate,
  DateTime timestamp,
  String rawData,
  String decodedData,
) async {
  String csvValue(String value) {
    return '"${value.replaceAll('"', '""')}"';
  }

  String twoDigits(int n) => n.toString().padLeft(2, '0');

  final month = twoDigits(timestamp.month);
  final day = twoDigits(timestamp.day);
  final year = timestamp.year;

  int hour = timestamp.hour;
  final minute = twoDigits(timestamp.minute);
  final period = hour >= 12 ? 'PM' : 'AM';

  int hour12 = hour % 12;
  if (hour12 == 0) {
    hour12 = 12;
  }

  final dateText = '$month/$day/$year';
  final timeText = '$hour12:$minute $period';

  final csv = StringBuffer();

  csv.writeln(
    'Protocol,Date,Time,Sample Rate (Hz),Raw Data,Decoded Data',
  );

  final cleanDecodedData = decodedData.replaceAll('\n', ' | ');

  csv.writeln(
    '${csvValue(protocol)},'
    '${csvValue(dateText)},'
    '${csvValue(timeText)},'
    '$sampleRate,'
    '${csvValue(rawData)},'
    '${csvValue(cleanDecodedData)}',
  );

  final safeProtocol = protocol.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_');

  final filename =
      'BENCH_SMX_${safeProtocol}_${year}-${month}-${day}_${hour12}-${minute}-$period.csv';

  await SharePlus.instance.share(
    ShareParams(
      files: [
        XFile.fromData(
          Uint8List.fromList(utf8.encode(csv.toString())),
          mimeType: 'text/csv',
        ),
      ],
      fileNameOverrides: [filename],
      subject: 'BENCH SMX Data Export',
      downloadFallbackEnabled: true,
    ),
  );
}
// Set your action name, define your arguments and return parameter,
// and then add the boilerplate code using the `</>` button on the right!
