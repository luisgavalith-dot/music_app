import 'dart:convert';
import 'dart:ffi';
import 'dart:typed_data';

import '../models/transcription_segment.dart';

final class WhisperHandle extends Opaque {}

class WhisperFFI {
  static final DynamicLibrary _lib = DynamicLibrary.open('libwhisper.so');
  static final DynamicLibrary _libc = DynamicLibrary.process();

  static final _malloc = _libc.lookupFunction<
    Pointer<Int8> Function(Int64),
    Pointer<Int8> Function(int)
  >('malloc');
  static final _free = _libc.lookupFunction<
    Void Function(Pointer<Int8>),
    void Function(Pointer<Int8>)
  >('free');

  static final _init = _lib.lookupFunction<
    Pointer<WhisperHandle> Function(Pointer<Int8>),
    Pointer<WhisperHandle> Function(Pointer<Int8>)
  >('whisper_ffi_init');
  static final _freeHandle = _lib.lookupFunction<
    Void Function(Pointer<WhisperHandle>),
    void Function(Pointer<WhisperHandle>)
  >('whisper_ffi_free');
  static final _transcribe = _lib.lookupFunction<
    Int32 Function(
      Pointer<WhisperHandle>,
      Pointer<Float>,
      Int32,
      Int32,
      Pointer<Int8>,
      Pointer<Pointer<Pointer<Int8>>>,
      Pointer<Pointer<Int64>>,
      Pointer<Pointer<Int64>>,
      Pointer<Int32>,
    ),
    int Function(
      Pointer<WhisperHandle>,
      Pointer<Float>,
      int,
      int,
      Pointer<Int8>,
      Pointer<Pointer<Pointer<Int8>>>,
      Pointer<Pointer<Int64>>,
      Pointer<Pointer<Int64>>,
      Pointer<Int32>,
    )
  >('whisper_ffi_transcribe');
  static final _freeResult = _lib.lookupFunction<
    Void Function(
      Pointer<Pointer<Int8>>,
      Pointer<Int64>,
      Pointer<Int64>,
      Int32,
    ),
    void Function(
      Pointer<Pointer<Int8>>,
      Pointer<Int64>,
      Pointer<Int64>,
      int,
    )
  >('whisper_ffi_free_result');

  static Pointer<WhisperHandle> init(String modelPath) {
    final bytes = utf8.encode(modelPath);
    final pathPtr = _malloc(bytes.length + 1);
    final list = pathPtr.asTypedList(bytes.length + 1);
    list.setAll(0, bytes);
    list[bytes.length] = 0;
    try {
      return _init(pathPtr);
    } finally {
      _free(pathPtr);
    }
  }

  static void free(Pointer<WhisperHandle> handle) {
    _freeHandle(handle);
  }

  static List<TranscriptionSegment> transcribe(
    Pointer<WhisperHandle> handle,
    Float32List samples,
    int threads,
    String language,
  ) {
    final nSamples = samples.length;
    final samplesPtr = _malloc(sizeOf<Float>() * nSamples).cast<Float>();
    try {
      samplesPtr.asTypedList(nSamples).setAll(0, samples);
      final langBytes = utf8.encode(language);
      final langPtr = _malloc(langBytes.length + 1);
      final langList = langPtr.asTypedList(langBytes.length + 1);
      langList.setAll(0, langBytes);
      langList[langBytes.length] = 0;
      try {
        final outTexts = _malloc(sizeOf<Pointer<Pointer<Int8>>>())
            .cast<Pointer<Pointer<Int8>>>();
        final outT0 = _malloc(sizeOf<Pointer<Int64>>()).cast<Pointer<Int64>>();
        final outT1 = _malloc(sizeOf<Pointer<Int64>>()).cast<Pointer<Int64>>();
        final outN = _malloc(sizeOf<Int32>()).cast<Int32>();
        try {
          final ret = _transcribe(
            handle,
            samplesPtr,
            nSamples,
            threads,
            langPtr,
            outTexts,
            outT0,
            outT1,
            outN,
          );
          if (ret != 0) {
            throw Exception('whisper_ffi_transcribe failed with code $ret');
          }
          final n = outN.value;
          final segments = <TranscriptionSegment>[];
          final textsPtr = outTexts.value;
          final t0Ptr = outT0.value;
          final t1Ptr = outT1.value;
          for (var i = 0; i < n; i++) {
            final cstrPtr = (textsPtr + i).value;
            final chars = <int>[];
            for (var j = 0; ; j++) {
              final v = (cstrPtr + j).value;
              if (v == 0) break;
              chars.add(v);
            }
            segments.add(TranscriptionSegment(
              index: i,
              text: utf8.decode(chars),
              startMs: (t0Ptr + i).value,
              endMs: (t1Ptr + i).value,
            ));
          }
          _freeResult(textsPtr, t0Ptr, t1Ptr, n);
          return segments;
        } finally {
          _free(outTexts.cast<Int8>());
          _free(outT0.cast<Int8>());
          _free(outT1.cast<Int8>());
          _free(outN.cast<Int8>());
        }
      } finally {
        _free(langPtr);
      }
    } finally {
      _free(samplesPtr.cast<Int8>());
    }
  }
}
