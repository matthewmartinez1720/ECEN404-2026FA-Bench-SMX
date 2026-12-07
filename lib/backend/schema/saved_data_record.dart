import 'dart:async';

import 'package:collection/collection.dart';

import '/backend/schema/util/firestore_util.dart';
import '/backend/schema/util/schema_util.dart';

import 'index.dart';
import '/flutter_flow/flutter_flow_util.dart';

class SavedDataRecord extends FirestoreRecord {
  SavedDataRecord._(
    DocumentReference reference,
    Map<String, dynamic> data,
  ) : super(reference, data) {
    _initializeFields();
  }

  // "protocol" field.
  String? _protocol;
  String get protocol => _protocol ?? '';
  bool hasProtocol() => _protocol != null;

  // "logMessage" field.
  String? _logMessage;
  String get logMessage => _logMessage ?? '';
  bool hasLogMessage() => _logMessage != null;

  // "timeStamp" field.
  DateTime? _timeStamp;
  DateTime? get timeStamp => _timeStamp;
  bool hasTimeStamp() => _timeStamp != null;

  // "waveformBits" field.
  List<int>? _waveformBits;
  List<int> get waveformBits => _waveformBits ?? const [];
  bool hasWaveformBits() => _waveformBits != null;

  // "sampleRate" field.
  int? _sampleRate;
  int get sampleRate => _sampleRate ?? 0;
  bool hasSampleRate() => _sampleRate != null;

  // "decodedData" field.
  String? _decodedData;
  String get decodedData => _decodedData ?? '';
  bool hasDecodedData() => _decodedData != null;

  void _initializeFields() {
    _protocol = snapshotData['protocol'] as String?;
    _logMessage = snapshotData['logMessage'] as String?;
    _timeStamp = snapshotData['timeStamp'] as DateTime?;
    _waveformBits = getDataList(snapshotData['waveformBits']);
    _sampleRate = castToType<int>(snapshotData['sampleRate']);
    _decodedData = snapshotData['decodedData'] as String?;
  }

  static CollectionReference get collection =>
      FirebaseFirestore.instance.collection('savedData');

  static Stream<SavedDataRecord> getDocument(DocumentReference ref) =>
      ref.snapshots().map((s) => SavedDataRecord.fromSnapshot(s));

  static Future<SavedDataRecord> getDocumentOnce(DocumentReference ref) =>
      ref.get().then((s) => SavedDataRecord.fromSnapshot(s));

  static SavedDataRecord fromSnapshot(DocumentSnapshot snapshot) =>
      SavedDataRecord._(
        snapshot.reference,
        mapFromFirestore(snapshot.data() as Map<String, dynamic>),
      );

  static SavedDataRecord getDocumentFromData(
    Map<String, dynamic> data,
    DocumentReference reference,
  ) =>
      SavedDataRecord._(reference, mapFromFirestore(data));

  @override
  String toString() =>
      'SavedDataRecord(reference: ${reference.path}, data: $snapshotData)';

  @override
  int get hashCode => reference.path.hashCode;

  @override
  bool operator ==(other) =>
      other is SavedDataRecord && reference.path == other.reference.path;
}

Map<String, dynamic> createSavedDataRecordData({
  String? protocol,
  String? logMessage,
  DateTime? timeStamp,
  int? sampleRate,
  String? decodedData,
}) {
  final firestoreData = mapToFirestore(
    <String, dynamic>{
      'protocol': protocol,
      'logMessage': logMessage,
      'timeStamp': timeStamp,
      'sampleRate': sampleRate,
      'decodedData': decodedData,
    }.withoutNulls,
  );

  return firestoreData;
}

class SavedDataRecordDocumentEquality implements Equality<SavedDataRecord> {
  const SavedDataRecordDocumentEquality();

  @override
  bool equals(SavedDataRecord? e1, SavedDataRecord? e2) {
    const listEquality = ListEquality();
    return e1?.protocol == e2?.protocol &&
        e1?.logMessage == e2?.logMessage &&
        e1?.timeStamp == e2?.timeStamp &&
        listEquality.equals(e1?.waveformBits, e2?.waveformBits) &&
        e1?.sampleRate == e2?.sampleRate &&
        e1?.decodedData == e2?.decodedData;
  }

  @override
  int hash(SavedDataRecord? e) => const ListEquality().hash([
        e?.protocol,
        e?.logMessage,
        e?.timeStamp,
        const ListEquality().hash(e?.waveformBits),
        e?.sampleRate,
        e?.decodedData
      ]);

  @override
  bool isValidKey(Object? o) => o is SavedDataRecord;
}
