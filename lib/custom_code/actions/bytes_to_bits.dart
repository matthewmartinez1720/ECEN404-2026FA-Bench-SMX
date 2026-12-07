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

//
Future<List<int>> bytesToBits(List<int> bytes) async {
  final bits = <int>[];

  for (final b in bytes) {
    for (int i = 7; i >= 0; i--) {
      bits.add((b >> i) & 1);
    }
  }

  return bits;
}

// Set your action name, define your arguments and return parameter,
// and then add the boilerplate code using the green button on the right!
