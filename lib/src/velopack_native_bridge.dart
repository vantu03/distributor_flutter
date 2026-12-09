// Copyright (c) 2026 Van Tu
// SPDX-License-Identifier: MIT

import 'dart:async';
import 'dart:convert';
import 'dart:ffi' as ffi;
import 'dart:io';

import 'package:ffi/ffi.dart';

import 'velopack_types.dart';

const _versionBufLen = 128;

final class _DistributorStartupStateStruct extends ffi.Struct {
  @ffi.Uint8()
  external int autoHookRan;

  @ffi.Uint8()
  external int isFirstRun;

  @ffi.Uint8()
  external int isRestarted;

  @ffi.Uint8()
  external int autoApplyDisabled;

  @ffi.Array(_versionBufLen)
  external ffi.Array<ffi.Uint8> firstRunVersion;

  @ffi.Array(_versionBufLen)
  external ffi.Array<ffi.Uint8> restartedVersion;
}

typedef _DartLogListenerNative = ffi.Void Function(
  ffi.Pointer<Utf8> ownedLevel,
  ffi.Pointer<Utf8> ownedMsg,
);

typedef _GetStartupStateNative = ffi.Void Function(
  ffi.Pointer<_DistributorStartupStateStruct> outState,
);
typedef _GetStartupStateDart = void Function(
  ffi.Pointer<_DistributorStartupStateStruct> outState,
);

typedef _SetLogListenerNative = ffi.Uint8 Function(
  ffi.Pointer<ffi.NativeFunction<_DartLogListenerNative>> listener,
  ffi.Uint8 replayBuffered,
);
typedef _SetLogListenerDart = int Function(
  ffi.Pointer<ffi.NativeFunction<_DartLogListenerNative>> listener,
  int replayBuffered,
);

typedef _FreeStringNative = ffi.Void Function(ffi.Pointer<Utf8> ptr);
typedef _FreeStringDart = void Function(ffi.Pointer<Utf8> ptr);

/// FFI bridge to the optional C/C++ startup & log trampoline compiled into
/// the Flutter desktop plugin (`linux/`, `windows/`, `macos/`).
///
/// In non-Flutter Dart VM runs (such as `dart run` or `flutter test`), the
/// plugin library is not loaded; every method degrades gracefully.
final class DistributorNativeBridge {
  DistributorNativeBridge._(
    this._getStartupState,
    this._setLogListener,
    this._freeString,
  );

  final _GetStartupStateDart _getStartupState;
  final _SetLogListenerDart _setLogListener;
  final _FreeStringDart _freeString;

  static bool _searched = false;
  static DistributorNativeBridge? _instance;

  /// Returns the loaded native plugin bridge, or `null` when unavailable.
  static DistributorNativeBridge? get instance {
    if (_searched) return _instance;
    _searched = true;
    _instance = _discover();
    return _instance;
  }

  static DistributorNativeBridge? _discover() {
    if (!Platform.isLinux && !Platform.isWindows && !Platform.isMacOS) {
      return null;
    }

    final candidates = <ffi.DynamicLibrary Function()>[
      ffi.DynamicLibrary.executable,
      if (!Platform.isWindows) ffi.DynamicLibrary.process,
      if (Platform.isLinux)
        () => ffi.DynamicLibrary.open('libdistributor_flutter_plugin.so'),
    ];

    for (final open in candidates) {
      try {
        final lib = open();
        final getStartupState = lib
            .lookupFunction<_GetStartupStateNative, _GetStartupStateDart>(
              'distributor_flutter_get_startup_state',
            );
        final setLogListener = lib
            .lookupFunction<_SetLogListenerNative, _SetLogListenerDart>(
              'distributor_flutter_set_log_listener',
            );
        final freeString = lib
            .lookupFunction<_FreeStringNative, _FreeStringDart>(
              'distributor_flutter_free_string',
            );
        return DistributorNativeBridge._(
          getStartupState,
          setLogListener,
          freeString,
        );
      } on ArgumentError {
        // Symbol not present in this module; try next candidate.
      }
    }
    return null;
  }

  /// Reads the startup lifecycle state captured by the pre-GUI native hook.
  VelopackStartupEvents readStartupState() {
    return using((arena) {
      final ptr = arena<_DistributorStartupStateStruct>();
      _getStartupState(ptr);
      final ref = ptr.ref;
      final firstRunVer = _readFixedUtf8(ref.firstRunVersion, _versionBufLen);
      final restartedVer = _readFixedUtf8(ref.restartedVersion, _versionBufLen);
      return VelopackStartupEvents(
        didAutoHookRun: ref.autoHookRan != 0,
        isFirstRun: ref.isFirstRun != 0,
        firstRunVersion: firstRunVer.isEmpty ? null : firstRunVer,
        isRestartedAfterUpdate: ref.isRestarted != 0,
        restartedVersion: restartedVer.isEmpty ? null : restartedVer,
        wasAutoApplyDisabled: ref.autoApplyDisabled != 0,
      );
    });
  }

  ffi.NativeCallable<_DartLogListenerNative>? _activeCallable;
  bool _detached = true;

  /// Attaches a thread-safe native log listener backed by the C trampoline.
  ///
  /// The C trampoline synchronously copies each log line on the emitting thread
  /// before forwarding heap-owned copies to the Dart `NativeCallable.listener`,
  /// which frees both strings through the exact same C runtime via
  /// `distributor_flutter_free_string`.
  bool attachLogger(
    void Function(VelopackLogLevel level, String message) onLog, {
    bool replayBuffered = true,
  }) {
    detachLogger();
    _detached = false;
    final callable = ffi.NativeCallable<_DartLogListenerNative>.listener((
      ffi.Pointer<Utf8> ownedLevel,
      ffi.Pointer<Utf8> ownedMessage,
    ) {
      String levelStr = 'info';
      String messageStr = '';
      try {
        if (ownedLevel != ffi.nullptr) {
          levelStr = ownedLevel.toDartString();
        }
        if (ownedMessage != ffi.nullptr) {
          messageStr = ownedMessage.toDartString();
        }
      } finally {
        if (ownedLevel != ffi.nullptr) {
          _freeString(ownedLevel);
        }
        if (ownedMessage != ffi.nullptr) {
          _freeString(ownedMessage);
        }
      }
      if (!_detached) {
        onLog(VelopackLogLevel.parse(levelStr), messageStr);
      }
    });

    final ok =
        _setLogListener(callable.nativeFunction, replayBuffered ? 1 : 0) != 0;
    if (!ok) {
      _detached = true;
      callable.close();
      return false;
    }
    _activeCallable = callable;
    return true;
  }

  /// Detaches the native log listener synchronously under the C mutex and
  /// closes the `NativeCallable` on the next event-loop turn so any already
  /// queued heap strings are still freed.
  void detachLogger() {
    final previous = _activeCallable;
    _activeCallable = null;
    _detached = true;
    _setLogListener(ffi.nullptr, 0);
    if (previous != null) {
      Timer.run(previous.close);
    }
  }
}

String _readFixedUtf8(ffi.Array<ffi.Uint8> array, int capacity) {
  final bytes = <int>[];
  for (var i = 0; i < capacity; i++) {
    final byte = array[i];
    if (byte == 0) break;
    bytes.add(byte);
  }
  if (bytes.isEmpty) return '';
  return utf8.decode(bytes, allowMalformed: true);
}
