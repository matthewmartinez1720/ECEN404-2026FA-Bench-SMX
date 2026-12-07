import 'package:flutter/material.dart'
    show ChangeNotifier, Color, Colors, VoidCallback;
import '/backend/backend.dart';
import '/backend/schema/structs/index.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'flutter_flow/flutter_flow_util.dart';

class FFAppState extends ChangeNotifier {
  static FFAppState _instance = FFAppState._internal();

  factory FFAppState() {
    return _instance;
  }

  FFAppState._internal();

  static void reset() {
    _instance = FFAppState._internal();
  }

  Future initializePersistedState() async {
    prefs = await SharedPreferences.getInstance();
    _safeInit(() {
      _selectedTheme = prefs.getString('ff_selectedTheme') ?? _selectedTheme;
    });
    _safeInit(() {
      _IsDarkMode = prefs.getBool('ff_IsDarkMode') ?? _IsDarkMode;
    });
  }

  void update(VoidCallback callback) {
    callback();
    notifyListeners();
  }

  late SharedPreferences prefs;

  List<String> _logMessages = ['Hello World'];
  List<String> get logMessages => _logMessages;
  set logMessages(List<String> value) {
    _logMessages = value;
  }

  void addToLogMessages(String value) {
    logMessages.add(value);
  }

  void removeFromLogMessages(String value) {
    logMessages.remove(value);
  }

  void removeAtIndexFromLogMessages(int index) {
    logMessages.removeAt(index);
  }

  void updateLogMessagesAtIndex(
    int index,
    String Function(String) updateFn,
  ) {
    logMessages[index] = updateFn(_logMessages[index]);
  }

  void insertAtIndexInLogMessages(int index, String value) {
    logMessages.insert(index, value);
  }

  String _selectedProtocol = '';
  String get selectedProtocol => _selectedProtocol;
  set selectedProtocol(String value) {
    _selectedProtocol = value;
  }

  bool _waitingFor = false;
  bool get waitingFor => _waitingFor;
  set waitingFor(bool value) {
    _waitingFor = value;
  }

  bool _displayData = false;
  bool get displayData => _displayData;
  set displayData(bool value) {
    _displayData = value;
  }

  bool _stopButton = false;
  bool get stopButton => _stopButton;
  set stopButton(bool value) {
    _stopButton = value;
  }

  bool _statusConnection = false;
  bool get statusConnection => _statusConnection;
  set statusConnection(bool value) {
    _statusConnection = value;
  }

  bool _isConnected = false;
  bool get isConnected => _isConnected;
  set isConnected(bool value) {
    _isConnected = value;
  }

  /// For showing status if app is connected to device
  String _statusText = 'Unconnected';
  String get statusText => _statusText;
  set statusText(String value) {
    _statusText = value;
  }

  String _lastRxHex = '\"\"';
  String get lastRxHex => _lastRxHex;
  set lastRxHex(String value) {
    _lastRxHex = value;
  }

  int _protocolByte = 0;
  int get protocolByte => _protocolByte;
  set protocolByte(int value) {
    _protocolByte = value;
  }

  String _dataFormat = 'HEX';
  String get dataFormat => _dataFormat;
  set dataFormat(String value) {
    _dataFormat = value;
  }

  /// MCU data to be converted
  List<int> _receivedBytes = [0, 0, 8, 165, 0];
  List<int> get receivedBytes => _receivedBytes;
  set receivedBytes(List<int> value) {
    _receivedBytes = value;
  }

  void addToReceivedBytes(int value) {
    receivedBytes.add(value);
  }

  void removeFromReceivedBytes(int value) {
    receivedBytes.remove(value);
  }

  void removeAtIndexFromReceivedBytes(int index) {
    receivedBytes.removeAt(index);
  }

  void updateReceivedBytesAtIndex(
    int index,
    int Function(int) updateFn,
  ) {
    receivedBytes[index] = updateFn(_receivedBytes[index]);
  }

  void insertAtIndexInReceivedBytes(int index, int value) {
    receivedBytes.insert(index, value);
  }

  String _logConsoleText = '';
  String get logConsoleText => _logConsoleText;
  set logConsoleText(String value) {
    _logConsoleText = value;
  }

  String _connectedDeviceId = '';
  String get connectedDeviceId => _connectedDeviceId;
  set connectedDeviceId(String value) {
    _connectedDeviceId = value;
  }

  String _connectedDeviceName = '';
  String get connectedDeviceName => _connectedDeviceName;
  set connectedDeviceName(String value) {
    _connectedDeviceName = value;
  }

  List<int> _waveformBits = [];
  List<int> get waveformBits => _waveformBits;
  set waveformBits(List<int> value) {
    _waveformBits = value;
  }

  void addToWaveformBits(int value) {
    waveformBits.add(value);
  }

  void removeFromWaveformBits(int value) {
    waveformBits.remove(value);
  }

  void removeAtIndexFromWaveformBits(int index) {
    waveformBits.removeAt(index);
  }

  void updateWaveformBitsAtIndex(
    int index,
    int Function(int) updateFn,
  ) {
    waveformBits[index] = updateFn(_waveformBits[index]);
  }

  void insertAtIndexInWaveformBits(int index, int value) {
    waveformBits.insert(index, value);
  }

  List<WaveformCaptureStruct> _waveformHistory = [];
  List<WaveformCaptureStruct> get waveformHistory => _waveformHistory;
  set waveformHistory(List<WaveformCaptureStruct> value) {
    _waveformHistory = value;
  }

  void addToWaveformHistory(WaveformCaptureStruct value) {
    waveformHistory.add(value);
  }

  void removeFromWaveformHistory(WaveformCaptureStruct value) {
    waveformHistory.remove(value);
  }

  void removeAtIndexFromWaveformHistory(int index) {
    waveformHistory.removeAt(index);
  }

  void updateWaveformHistoryAtIndex(
    int index,
    WaveformCaptureStruct Function(WaveformCaptureStruct) updateFn,
  ) {
    waveformHistory[index] = updateFn(_waveformHistory[index]);
  }

  void insertAtIndexInWaveformHistory(int index, WaveformCaptureStruct value) {
    waveformHistory.insert(index, value);
  }

  int _sampleRate = 0;
  int get sampleRate => _sampleRate;
  set sampleRate(int value) {
    _sampleRate = value;
  }

  int _capturedProtocol = 0;
  int get capturedProtocol => _capturedProtocol;
  set capturedProtocol(int value) {
    _capturedProtocol = value;
  }

  String _selectedTheme = '';
  String get selectedTheme => _selectedTheme;
  set selectedTheme(String value) {
    _selectedTheme = value;
    prefs.setString('ff_selectedTheme', value);
  }

  bool _IsDarkMode = false;
  bool get IsDarkMode => _IsDarkMode;
  set IsDarkMode(bool value) {
    _IsDarkMode = value;
    prefs.setBool('ff_IsDarkMode', value);
  }

  int _batteryPercentage = -1;
  int get batteryPercentage => _batteryPercentage;
  set batteryPercentage(int value) {
    _batteryPercentage = value;
  }
}

void _safeInit(Function() initializeField) {
  try {
    initializeField();
  } catch (_) {}
}

Future _safeInitAsync(Function() initializeField) async {
  try {
    await initializeField();
  } catch (_) {}
}
