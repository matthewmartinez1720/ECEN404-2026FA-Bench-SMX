import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/intl.dart';
import 'package:timeago/timeago.dart' as timeago;
import 'lat_lng.dart';
import 'place.dart';
import 'uploaded_file.dart';
import '/backend/backend.dart';
import 'package:cloud_firestore/cloud_firestore.dart' hide Type;
import '/backend/schema/structs/index.dart';
import '/flutter_flow/ff_builtin_enums.dart';
import '/auth/firebase_auth/auth_util.dart';

String receivedData(
  List<int> bytes,
  String mode,
  int protocol,
) {
  if (bytes.isEmpty) return '';

  // Converts bytes into the selected display format.
  String formatBytes(List<int> data) {
    if (mode == 'DEC') {
      return data.join(' ');
    }

    if (mode == 'ASCII') {
      return String.fromCharCodes(
        data.map((b) => (b >= 32 && b <= 126) ? b : 46),
      );
    }

    if (mode == 'BIN') {
      return data.map((b) => b.toRadixString(2).padLeft(8, '0')).join(' ');
    }

    return data
        .map((b) => b.toRadixString(16).padLeft(2, '0').toUpperCase())
        .join(' ');
  }

  // SPI protocol
  if (protocol == 1 || protocol == 17 || protocol == 33 || protocol == 49) {
    int index = 1; // Skip global error byte

    List<int> allMosi = [];
    List<int> allMiso = [];

    while (index + 1 < bytes.length) {
      int header = (bytes[index] << 8) | bytes[index + 1];
      index += 2;

      int lengthBits = header & 0x0FFF;
      int lengthBytes = (lengthBits + 7) ~/ 8;

      for (int i = 0; i < lengthBytes; i++) {
        if (index + 1 >= bytes.length) break;

        allMosi.add(bytes[index]);
        allMiso.add(bytes[index + 1]);
        index += 2;
      }
    }

    return 'MOSI: ${formatBytes(allMosi)}\n'
        'MISO: ${formatBytes(allMiso)}';
  }

  // retain original formatting.
  return formatBytes(bytes);
}

String? bitsToString(List<int>? bits) {
  return bits?.toString() ?? '[]';
}

String decodeData(
  List<int> bytes,
  int protocol,
) {
  // SPI
  if (bytes.isEmpty) return '';

  if (protocol == 1 || protocol == 17 || protocol == 33 || protocol == 49) {
    int errorFlags = bytes[0]; // First byte for errors
    int index = 1; // Skip the error byte
    int transactionNumber = 1;
    int errorCount = 0;

    List<String> output = [];

    while (index + 1 < bytes.length) {
      // Original 2-byte SPI header
      int header = (bytes[index] << 8) | bytes[index + 1];
      index += 2;

      bool error = (header & 0x8000) != 0;
      bool truncated = (header & 0x4000) != 0;

      int lengthBits = header & 0x0FFF;
      int lengthBytes = (lengthBits + 7) ~/ 8;

      List<int> mosi = [];
      List<int> miso = [];

      for (int i = 0; i < lengthBytes; i++) {
        if (index >= bytes.length) break;
        mosi.add(bytes[index]);
        index++;

        if (index >= bytes.length) break;
        miso.add(bytes[index]);
        index++;
      }

      String mosiText = mosi
          .map((b) => b.toRadixString(16).padLeft(2, '0').toUpperCase())
          .join(' ');

      String misoText = miso
          .map((b) => b.toRadixString(16).padLeft(2, '0').toUpperCase())
          .join(' ');

      output.add('Transaction $transactionNumber');
      output.add('MOSI: $mosiText');
      output.add('MISO: $misoText');
      output.add('Length: $lengthBits bits');

      if (error) {
        output.add('ERROR');
      }

      if (truncated) {
        output.add('TRUNCATED');
      }

      output.add('');

      transactionNumber++;
    }

    // Error detection from the first byte
    if ((errorFlags & 0x01) != 0) {
      output.add('ERROR: CS low at start. Check probe connection');
      errorCount++;
    }

    if ((errorFlags & 0x02) != 0) {
      output.add('ERROR: CS window with no SCLK. Check probe connection');
      errorCount++;
    }

    if ((errorFlags & 0x04) != 0) {
      output.add('ERROR: Clock edges while CS high');
      errorCount++;
    }

    if ((errorFlags & 0x08) != 0) {
      output.add('ERROR: Clock idle level did not match SPI mode');
      errorCount++;
    }

    output.add('Total Errors: $errorCount');

    return output.join('\n');
  }

// I2C
  if (protocol == 2) {
    if (bytes.isEmpty) return '';

    int errorFlags = bytes[0];
    int index = 1;
    int transactionNumber = 1;
    int errorCount = 0;

    List<String> output = [];

    while (index + 1 < bytes.length) {
      int header = (bytes[index] << 8) | bytes[index + 1];
      index += 2;

      bool error = (header & 0x8000) != 0;
      bool truncated = (header & 0x4000) != 0;

      int lengthBits = header & 0x0FFF;
      int lengthBytes = (lengthBits + 7) ~/ 8;

      // Need payload plus START trailer
      if (index + lengthBytes >= bytes.length) {
        output.add('INCOMPLETE I2C RECORD');
        break;
      }

      List<int> data = bytes.sublist(
        index,
        index + lengthBytes,
      );
      index += lengthBytes;

      String bits = data
          .map((b) => b.toRadixString(2).padLeft(8, '0'))
          .join('')
          .substring(0, lengthBits);

      // Address = first 7 bits, R/W = next bit
      if (bits.length < 9) {
        output.add('INCOMPLETE I2C TRANSFER');
        break;
      }

      String addressBits = bits.substring(0, 7);
      int address = int.parse(addressBits, radix: 2);

      String rwBit = bits.substring(7, 8);
      String direction = rwBit == '0' ? 'Write' : 'Read';

      List<String> dataBinary = [];
      List<String> dataHex = [];
      List<String> ackBits = [];

      // First ACK/NACK after address + R/W
      int bitIndex = 8;

      if (bitIndex < bits.length) {
        ackBits.add(bits[bitIndex]);
        bitIndex++;
      }

      // Each data byte is followed by ACK/NACK
      while (bitIndex + 9 <= bits.length) {
        String valueBits = bits.substring(
          bitIndex,
          bitIndex + 8,
        );

        int value = int.parse(valueBits, radix: 2);

        dataBinary.add(valueBits);

        dataHex.add(
          '0x${value.toRadixString(16).padLeft(2, '0').toUpperCase()}',
        );

        bitIndex += 8;

        ackBits.add(bits[bitIndex]);
        bitIndex++;
      }

      // Repeated START trailer (parse but don't display)
      int trailer = bytes[index++];
      int startCount = trailer & 0x7F;

      bool incompleteTrailer = false;

      for (int i = 0; i < startCount; i++) {
        if (index + 1 >= bytes.length) {
          incompleteTrailer = true;
          break;
        }

        index += 2;
      }

      if (incompleteTrailer) {
        output.add('INCOMPLETE START TRAILER');
        break;
      }

      // Display
      output.add('Transaction $transactionNumber');
      output.add('Error: ${error ? 'Yes' : 'No'}');
      output.add('Length: $lengthBits bits');

      // Only display truncation when it occurs
      if (truncated) {
        output.add('TRUNCATED');
      }

      output.add('');

      output.add('START');
      output.add(
        'Address: 0x${address.toRadixString(16).padLeft(2, '0').toUpperCase()} '
        '($addressBits)',
      );
      output.add('R/W: ${direction.toUpperCase()} ($rwBit)');

      if (ackBits.isNotEmpty) {
        output.add(
          'ACK: ${ackBits[0]} '
          '(${ackBits[0] == '0' ? 'ACK' : 'NACK'})',
        );
      }

      output.add('');

      for (int i = 0; i < dataBinary.length; i++) {
        output.add('Data: ${dataHex[i]} (${dataBinary[i]})');

        if (i + 1 < ackBits.length) {
          String ack = ackBits[i + 1];
          output.add(
            'ACK: $ack (${ack == '0' ? 'ACK' : 'NACK'})',
          );
        }

        output.add('');
      }

      output.add('STOP');
      output.add('');
      transactionNumber++;
    }

    // Error flags
    if ((errorFlags & 0x01) != 0) {
      output.add(
        'ERROR: SCL or SDA low at start. Check probe connection',
      );
      errorCount++;
    }

    if ((errorFlags & 0x02) != 0) {
      output.add(
        'ERROR: SCL clocked but no START seen',
      );
      errorCount++;
    }

    output.add('Total Errors: $errorCount');

    return output.join('\n');
  }

// UART
  if (bytes.isEmpty) return '';

  if (protocol == 3 || protocol == 5 || protocol == 6 || protocol == 7) {
    int errorFlags = bytes[0]; // First byte for errors
    int index = 1; // Skip the error byte
    int transactionNumber = 1;
    int errorCount = 0;

    List<String> output = [];

    // Decode UART header and payload
    if (index + 1 < bytes.length) {
      int header = (bytes[index] << 8) | bytes[index + 1];
      index += 2;

      int bitTicks = header & 0x0FFF;
      List<int> data = bytes.sublist(index);

      String hex = data
          .map((b) => b.toRadixString(16).padLeft(2, '0').toUpperCase())
          .join(' ');

      // Convert hex to ASCII
      String ascii = String.fromCharCodes(
        data.map((b) => (b >= 32 && b <= 126) ? b : 46),
      );

      output.add('Data (HEX): $hex');
      output.add('ASCII: $ascii');
      output.add('Bytes: ${data.length}');

      // Calculate estimated baud rate
      if (bitTicks > 0) {
        int baudRate = (1 / (bitTicks * 250e-9)).round();
        output.add('Estimated Baud Rate: $baudRate');
      } else {
        output.add('Estimated Baud Rate: 0');
      }

      if ((header & 0x8000) != 0) output.add('ERROR');
    } else {
      output.add('INCOMPLETE UART HEADER');
    }

    // Error detection from the first byte
    if ((errorFlags & 0x01) != 0) {
      output.add('ERROR: RX low at start. Check probe connection');
      errorCount++;
    }

    if ((errorFlags & 0x02) != 0) {
      output.add('ERROR: framing error (bad stop bit)');
      errorCount++;
    }

    output.add('Total Errors: $errorCount');

    return output.join('\n');
  }

// CAN
  if (bytes.isEmpty) return '';

  if (protocol == 4) {
    int errorFlags = bytes[0]; // First byte for errors
    int index = 1; // Skip the error byte
    int transactionNumber = 1;
    int errorCount = 0;

    List<String> output = [];

    // Decode CAN frames
    while (index < bytes.length) {
      int header = bytes[index++];

      bool extended = (header & 0x80) != 0;
      bool remote = (header & 0x40) != 0;
      bool crcError = (header & 0x20) != 0;
      bool stuffError = (header & 0x10) != 0;

      int dlc = header & 0x0F;
      int idBytes = extended ? 4 : 2;
      int dataBytes = remote ? 0 : dlc;

      if (index + idBytes + dataBytes + 2 > bytes.length) {
        output.add('INCOMPLETE CAN FRAME');
        break;
      }

      int id = 0;
      for (int i = 0; i < idBytes; i++) {
        id = (id << 8) | bytes[index++];
      }

      id &= extended ? 0x1FFFFFFF : 0x7FF;

      List<int> data = bytes.sublist(index, index + dataBytes);
      index += dataBytes;

      int crc = ((bytes[index] & 0x7F) << 8) | bytes[index + 1];
      index += 2;

      String hex = data
          .map((b) => b.toRadixString(16).padLeft(2, '0').toUpperCase())
          .join(' ');

      output.add('Frame $transactionNumber');
      output.add('Type: ${extended ? "Extended" : "Standard"}');
      output.add('ID: 0x${id.toRadixString(16).toUpperCase()}');
      output.add('DLC: $dlc');
      output.add('Data (HEX): ${remote ? "Remote Request" : hex}');
      output.add('CRC: 0x${crc.toRadixString(16).toUpperCase()}');

      if (crcError) output.add('ERROR: CRC error');
      if (stuffError) output.add('ERROR: Stuff error');

      output.add('');
      transactionNumber++;
    }

    // Error detection from the first byte
    if ((errorFlags & 0x01) != 0) {
      output.add('ERROR: RX dominant at start. Check probe connection');
      errorCount++;
    }

    if ((errorFlags & 0x02) != 0) {
      output.add('ERROR: No ACK');
      errorCount++;
    }

    if ((errorFlags & 0x04) != 0) {
      output.add('ERROR: CRC error');
      errorCount++;
    }

    if ((errorFlags & 0x08) != 0) {
      output.add('ERROR: Stuff error');
      errorCount++;
    }

    output.add('Total Errors: $errorCount');

    return output.join('\n');
  }

  return '';
}

String displayIndex(int index) {
  return (index + 1).toString();
}
