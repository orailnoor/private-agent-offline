import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

/// Records agent runs as JSONL training data for fine-tuning a small
/// on-device model ("a big model teaches a small one").
///
/// One file per day in the app's external files folder:
///   `/sdcard/Android/data/com.privateagent.private_agent/files/traces/agent-YYYY-MM-DD.jsonl`
/// Pull them with:
///   adb pull /sdcard/Android/data/com.privateagent.private_agent/files/traces
///
/// Line types:
///   {"type":"step", "run":..., "step":n, "goal":..., "messages":[...exact request...],
///    "output":"(raw model reply)", "action":{...}|null, "ok":bool|null,
///    "screen_changed":bool|null, "model":..., "compact":bool, "ts":...}
///   {"type":"outcome", "run":..., "status":"success|failed|cancelled", "steps":n, "ts":...}
///
/// Only runs with outcome "success" should be used for training.
class TraceRecorder {
  TraceRecorder._();
  static final TraceRecorder instance = TraceRecorder._();

  String? _runId;
  IOSink? _sink;
  String? _openPath;

  bool get isRecording => _runId != null;

  /// Starts a new run. Safe to call when recording is off (no-op).
  Future<void> startRun({required bool enabled}) async {
    if (!enabled) {
      _runId = null;
      return;
    }
    _runId = DateTime.now().microsecondsSinceEpoch.toRadixString(36);
    await _ensureSink();
  }

  Future<void> recordStep({
    required int step,
    required String goal,
    required List<Map<String, String>> messages,
    required String output,
    Map<String, dynamic>? action,
    bool? ok,
    bool? screenChanged,
    String model = '',
    bool compact = false,
  }) async {
    if (_runId == null) return;
    await _write({
      'type': 'step',
      'run': _runId,
      'step': step,
      'goal': goal,
      'messages': messages,
      'output': output,
      'action': action,
      'ok': ok,
      'screen_changed': screenChanged,
      'model': model,
      'compact': compact,
      'ts': DateTime.now().toIso8601String(),
    });
  }

  /// Whether the screen changed after step [step]'s action (known only at the
  /// next observation). Joined to the step line by (run, step).
  Future<void> recordEffect({required int step, required bool screenChanged}) async {
    if (_runId == null) return;
    await _write({
      'type': 'effect',
      'run': _runId,
      'step': step,
      'screen_changed': screenChanged,
    });
  }

  Future<void> endRun({required String status, required int steps}) async {
    if (_runId == null) return;
    await _write({
      'type': 'outcome',
      'run': _runId,
      'status': status,
      'steps': steps,
      'ts': DateTime.now().toIso8601String(),
    });
    await _sink?.flush();
    _runId = null;
  }

  Future<void> _write(Map<String, dynamic> record) async {
    try {
      await _ensureSink();
      _sink?.writeln(jsonEncode(record));
    } catch (e) {
      debugPrint('[TraceRecorder] write failed: $e');
    }
  }

  Future<void> _ensureSink() async {
    final day = DateTime.now().toIso8601String().substring(0, 10);
    final base = await getExternalStorageDirectory() ??
        await getApplicationDocumentsDirectory();
    final dir = Directory('${base.path}/traces');
    if (!dir.existsSync()) dir.createSync(recursive: true);
    final path = '${dir.path}/agent-$day.jsonl';
    if (_openPath == path && _sink != null) return;
    await _sink?.flush();
    await _sink?.close();
    _sink = File(path).openWrite(mode: FileMode.append);
    _openPath = path;
  }
}
