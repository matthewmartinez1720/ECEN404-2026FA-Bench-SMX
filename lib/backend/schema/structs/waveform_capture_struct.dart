// ignore_for_file: unnecessary_getters_setters

import 'package:cloud_firestore/cloud_firestore.dart' hide Type;

import '/backend/schema/util/firestore_util.dart';
import '/backend/schema/util/schema_util.dart';

import 'index.dart';
import '/flutter_flow/flutter_flow_util.dart';

class WaveformCaptureStruct extends FFFirebaseStruct {
  WaveformCaptureStruct({
    String? protocol,
    List<int>? bits,
    FirestoreUtilData firestoreUtilData = const FirestoreUtilData(),
  })  : _protocol = protocol,
        _bits = bits,
        super(firestoreUtilData);

  // "protocol" field.
  String? _protocol;
  String get protocol => _protocol ?? '';
  set protocol(String? val) => _protocol = val;

  bool hasProtocol() => _protocol != null;

  // "bits" field.
  List<int>? _bits;
  List<int> get bits => _bits ?? const [];
  set bits(List<int>? val) => _bits = val;

  void updateBits(Function(List<int>) updateFn) {
    updateFn(_bits ??= []);
  }

  bool hasBits() => _bits != null;

  static WaveformCaptureStruct fromMap(Map<String, dynamic> data) =>
      WaveformCaptureStruct(
        protocol: data['protocol'] as String?,
        bits: getDataList(data['bits']),
      );

  static WaveformCaptureStruct? maybeFromMap(dynamic data) => data is Map
      ? WaveformCaptureStruct.fromMap(data.cast<String, dynamic>())
      : null;

  Map<String, dynamic> toMap() => {
        'protocol': _protocol,
        'bits': _bits,
      }.withoutNulls;

  @override
  Map<String, dynamic> toSerializableMap() => {
        'protocol': serializeParam(
          _protocol,
          ParamType.String,
        ),
        'bits': serializeParam(
          _bits,
          ParamType.int,
          isList: true,
        ),
      }.withoutNulls;

  static WaveformCaptureStruct fromSerializableMap(Map<String, dynamic> data) =>
      WaveformCaptureStruct(
        protocol: deserializeParam(
          data['protocol'],
          ParamType.String,
          false,
        ),
        bits: deserializeParam<int>(
          data['bits'],
          ParamType.int,
          true,
        ),
      );

  @override
  String toString() => 'WaveformCaptureStruct(${toMap()})';

  @override
  bool operator ==(Object other) {
    const listEquality = ListEquality();
    return other is WaveformCaptureStruct &&
        protocol == other.protocol &&
        listEquality.equals(bits, other.bits);
  }

  @override
  int get hashCode =>
      const ListEquality().hash([protocol, const ListEquality().hash(bits)]);
}

WaveformCaptureStruct createWaveformCaptureStruct({
  String? protocol,
  Map<String, dynamic> fieldValues = const {},
  bool clearUnsetFields = true,
  bool create = false,
  bool delete = false,
}) =>
    WaveformCaptureStruct(
      protocol: protocol,
      firestoreUtilData: FirestoreUtilData(
        clearUnsetFields: clearUnsetFields,
        create: create,
        delete: delete,
        fieldValues: fieldValues,
      ),
    );

WaveformCaptureStruct? updateWaveformCaptureStruct(
  WaveformCaptureStruct? waveformCapture, {
  bool clearUnsetFields = true,
  bool create = false,
}) =>
    waveformCapture
      ?..firestoreUtilData = FirestoreUtilData(
        clearUnsetFields: clearUnsetFields,
        create: create,
      );

void addWaveformCaptureStructData(
  Map<String, dynamic> firestoreData,
  WaveformCaptureStruct? waveformCapture,
  String fieldName, [
  bool forFieldValue = false,
]) {
  firestoreData.remove(fieldName);
  if (waveformCapture == null) {
    return;
  }
  if (waveformCapture.firestoreUtilData.delete) {
    firestoreData[fieldName] = FieldValue.delete();
    return;
  }
  final clearFields =
      !forFieldValue && waveformCapture.firestoreUtilData.clearUnsetFields;
  if (clearFields) {
    firestoreData[fieldName] = <String, dynamic>{};
  }
  final waveformCaptureData =
      getWaveformCaptureFirestoreData(waveformCapture, forFieldValue);
  final nestedData =
      waveformCaptureData.map((k, v) => MapEntry('$fieldName.$k', v));

  final mergeFields = waveformCapture.firestoreUtilData.create || clearFields;
  firestoreData
      .addAll(mergeFields ? mergeNestedFields(nestedData) : nestedData);
}

Map<String, dynamic> getWaveformCaptureFirestoreData(
  WaveformCaptureStruct? waveformCapture, [
  bool forFieldValue = false,
]) {
  if (waveformCapture == null) {
    return {};
  }
  final firestoreData = mapToFirestore(waveformCapture.toMap());

  // Add any Firestore field values
  mapToFirestore(waveformCapture.firestoreUtilData.fieldValues)
      .forEach((k, v) => firestoreData[k] = v);

  return forFieldValue ? mergeNestedFields(firestoreData) : firestoreData;
}

List<Map<String, dynamic>> getWaveformCaptureListFirestoreData(
  List<WaveformCaptureStruct>? waveformCaptures,
) =>
    waveformCaptures
        ?.map((e) => getWaveformCaptureFirestoreData(e, true))
        .toList() ??
    [];
