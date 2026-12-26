import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:llama_flutter_android/llama_flutter_android.dart';
import 'package:path_provider/path_provider.dart';

import 'settings_service.dart';

/// A GGUF model the app can download in one tap.
class LocalModelPreset {
  final String name;
  final String fileName;
  final String url;
  final int bytes;
  final String note;
  const LocalModelPreset(
    this.name,
    this.fileName,
    this.url,
    this.bytes,
    this.note,
  );
}

enum LocalModelStatus { idle, downloading, loading, ready, error }

/// Runs a GGUF model inside the app with llama.cpp (the same engine as the
/// PrivateLM app). The agent talks to it directly: no server, no internet.
///
/// Models live in the app's external files folder so they can also be copied
/// in over USB:
///   adb push model.gguf /sdcard/Android/data/com.privateagent.private_agent/files/models/
class LocalModelService extends ChangeNotifier {
  LocalModelService._();
  static final LocalModelService instance = LocalModelService._();

  static const presets = <LocalModelPreset>[
    LocalModelPreset(
      'Qwen2.5 1.5B Instruct',
      'Qwen2.5-1.5B-Instruct-Q4_K_M.gguf',
      'https://huggingface.co/bartowski/Qwen2.5-1.5B-Instruct-GGUF/resolve/main/Qwen2.5-1.5B-Instruct-Q4_K_M.gguf',
      986048768,
      'Base for the fine-tune. Good speed on most phones.',
    ),
    LocalModelPreset(
      'Qwen2.5 3B Instruct',
      'Qwen2.5-3B-Instruct-Q4_K_M.gguf',
      'https://huggingface.co/bartowski/Qwen2.5-3B-Instruct-GGUF/resolve/main/Qwen2.5-3B-Instruct-Q4_K_M.gguf',
      1929903264,
      'Smarter, about half the speed. Needs 8 GB RAM.',
    ),
    LocalModelPreset(
      'Qwen2.5 0.5B Instruct',
      'Qwen2.5-0.5B-Instruct-Q4_K_M.gguf',
      'https://huggingface.co/bartowski/Qwen2.5-0.5B-Instruct-GGUF/resolve/main/Qwen2.5-0.5B-Instruct-Q4_K_M.gguf',
      397808192,
      'Tiny and fast. Mostly useful after fine-tuning.',
    ),
  ];

  LocalModelStatus status = LocalModelStatus.idle;

  /// 0..1 while downloading or loading.
  double progress = 0;

  /// Human-readable state line for the UI.
  String message = 'No model loaded';

  /// File name of the model being downloaded (for the progress row).
  String downloadingName = '';

  String loadedPath = '';
  String backend = '';
  double lastTokensPerSecond = 0;
  int lastPromptMs = 0;

  LlamaController? _controller;
  Future<void>? _loading;
  Future<void> _queue = Future.value();
  http.Client? _downloadClient;
  bool _cancelDownload = false;

  bool get isReady => status == LocalModelStatus.ready && _controller != null;
  bool get isBusy =>
      status == LocalModelStatus.downloading ||
      status == LocalModelStatus.loading;

  void _set(LocalModelStatus s, String msg, {double? p}) {
    status = s;
    message = msg;
    if (p != null) progress = p;
    notifyListeners();
  }

  // ------------------------------------------------------------------
  // Files
  // ------------------------------------------------------------------

  Future<Directory> modelsDir() async {
    final base =
        await getExternalStorageDirectory() ??
        await getApplicationDocumentsDirectory();
    final dir = Directory('${base.path}/models');
    if (!dir.existsSync()) dir.createSync(recursive: true);
    return dir;
  }

  /// GGUF files in the models folder, largest first.
  Future<List<File>> listModels() async {
    final dir = await modelsDir();
    final files =
        dir
            .listSync()
            .whereType<File>()
            .where((f) => f.path.toLowerCase().endsWith('.gguf'))
            .toList()
          ..sort((a, b) => b.lengthSync().compareTo(a.lengthSync()));
    return files;
  }

  Future<void> deleteModel(String path) async {
    if (path == loadedPath) await unload();
    final f = File(path);
    if (f.existsSync()) f.deleteSync();
    if (SettingsService.instance.localModelPath == path) {
      await SettingsService.instance.setLocalModelPath('');
    }
    notifyListeners();
  }

  /// Downloads [url] into the models folder. Resumes a partial download.
  Future<String?> download(String url, {String? fileName}) async {
    if (isBusy) return null;
    final name =
        fileName ??
        Uri.parse(url).pathSegments.lastWhere(
          (s) => s.isNotEmpty,
          orElse: () => 'model.gguf',
        );
    final dir = await modelsDir();
    final target = File('${dir.path}/$name');
    if (target.existsSync()) return target.path;
    final part = File('${target.path}.part');

    _cancelDownload = false;
    downloadingName = name;
    _set(LocalModelStatus.downloading, 'Downloading $name…', p: 0);
    final client = http.Client();
    _downloadClient = client;
    try {
      final have = part.existsSync() ? part.lengthSync() : 0;
      final req = http.Request('GET', Uri.parse(url));
      if (have > 0) req.headers['Range'] = 'bytes=$have-';
      final res = await client.send(req);
      if (res.statusCode != 200 && res.statusCode != 206) {
        throw HttpException('HTTP ${res.statusCode}');
      }
      final resumed = res.statusCode == 206;
      final total = (res.contentLength ?? 0) + (resumed ? have : 0);
      var received = resumed ? have : 0;
      final sink = part.openWrite(
        mode: resumed ? FileMode.append : FileMode.write,
      );
      var lastNotify = DateTime.now();
      try {
        await for (final chunk in res.stream) {
          if (_cancelDownload) throw const _Cancelled();
          sink.add(chunk);
          received += chunk.length;
          if (DateTime.now().difference(lastNotify).inMilliseconds > 250) {
            lastNotify = DateTime.now();
            progress = total > 0 ? received / total : 0;
            message =
                'Downloading $name… '
                '${_mb(received)} / ${total > 0 ? _mb(total) : '?'}';
            notifyListeners();
          }
        }
      } finally {
        await sink.flush();
        await sink.close();
      }
      await part.rename(target.path);
      downloadingName = '';
      _set(
        _controller != null ? LocalModelStatus.ready : LocalModelStatus.idle,
        'Downloaded $name',
        p: 1,
      );
      return target.path;
    } on _Cancelled {
      downloadingName = '';
      _set(
        _controller != null ? LocalModelStatus.ready : LocalModelStatus.idle,
        'Download paused. Tap again to resume.',
      );
      return null;
    } catch (e) {
      downloadingName = '';
      _set(LocalModelStatus.error, 'Download failed: $e');
      return null;
    } finally {
      client.close();
      _downloadClient = null;
    }
  }

  void cancelDownload() {
    _cancelDownload = true;
    _downloadClient?.close();
  }

  /// Lets the user pick a .gguf file and copies it into the models folder.
  Future<String?> importFromPicker() async {
    if (isBusy) return null;
    final picked = await FilePicker.pickFiles(type: FileType.any);
    if (picked.isEmpty) return null;
    final file = picked.first;
    if (!file.name.toLowerCase().endsWith('.gguf')) {
      _set(
        status == LocalModelStatus.error ? LocalModelStatus.idle : status,
        'Pick a .gguf file',
      );
      return null;
    }
    final dir = await modelsDir();
    final target = File('${dir.path}/${file.name}');
    final total = await file.length() ?? 0;
    downloadingName = file.name;
    _set(LocalModelStatus.downloading, 'Copying ${file.name}…', p: 0);
    try {
      final sink = target.openWrite();
      var copied = 0;
      await for (final chunk in file.readAsByteStream()) {
        sink.add(chunk);
        copied += chunk.length;
        if (total > 0) {
          progress = copied / total;
          message = 'Copying ${file.name}… ${_mb(copied)} / ${_mb(total)}';
          notifyListeners();
        }
      }
      await sink.flush();
      await sink.close();
      downloadingName = '';
      _set(
        _controller != null ? LocalModelStatus.ready : LocalModelStatus.idle,
        'Imported ${file.name}',
        p: 1,
      );
      return target.path;
    } catch (e) {
      downloadingName = '';
      if (target.existsSync()) target.deleteSync();
      _set(LocalModelStatus.error, 'Import failed: $e');
      return null;
    }
  }

  // ------------------------------------------------------------------
  // Engine
  // ------------------------------------------------------------------

  /// Loads [path] (unloading any other model) and remembers it.
  Future<void> load(String path) async {
    if (_loading != null) return _loading;
    final f = File(path);
    if (!f.existsSync()) {
      _set(LocalModelStatus.error, 'Model file not found: $path');
      return;
    }
    _loading = _load(path).whenComplete(() => _loading = null);
    return _loading;
  }

  Future<void> _load(String path) async {
    final name = path.split('/').last;
    _set(LocalModelStatus.loading, 'Loading $name…', p: 0);
    await unload(notify: false);
    final settings = SettingsService.instance;
    final controller = LlamaController();
    StreamSubscription<double>? progressSub;
    try {
      // The plugin can still hold a model from before a hot restart.
      try {
        if (await controller.isModelLoaded()) await controller.dispose();
      } catch (_) {}

      var gpuLayers = 0;
      var gpuName = '';
      if (settings.localUseGpu) {
        try {
          final gpu = await controller.detectGpu();
          gpuName = gpu.gpuName;
          final need = (File(path).lengthSync() * 1.25).round();
          if (gpu.vulkanSupported &&
              gpu.recommendedGpuLayers > 0 &&
              (gpu.freeRamBytes <= 0 || need < gpu.freeRamBytes)) {
            gpuLayers = gpu.recommendedGpuLayers;
          }
        } catch (e) {
          debugPrint('[LocalModel] GPU detect failed: $e');
        }
      }
      final threads = _threads(gpuLayers > 0);
      progressSub = controller.loadProgress.listen((p) {
        progress = p > 1 ? p / 100 : p;
        notifyListeners();
      });
      final sw = Stopwatch()..start();
      await controller.loadModel(
        modelPath: path,
        threads: threads,
        contextSize: settings.localContextSize,
        gpuLayers: gpuLayers,
      );
      _controller = controller;
      loadedPath = path;
      backend = gpuLayers > 0
          ? 'GPU ($gpuLayers layers, $gpuName)'
          : 'CPU ($threads threads)';
      if (settings.localModelPath != path) {
        await settings.setLocalModelPath(path);
      }
      _set(
        LocalModelStatus.ready,
        '$name ready on $backend in ${(sw.elapsedMilliseconds / 1000).toStringAsFixed(1)}s',
        p: 1,
      );
    } catch (e) {
      try {
        await controller.dispose();
      } catch (_) {}
      _controller = null;
      loadedPath = '';
      _set(LocalModelStatus.error, 'Could not load $name: ${_short(e)}');
    } finally {
      await progressSub?.cancel();
    }
  }

  int _threads(bool gpu) {
    final cores = Platform.numberOfProcessors;
    // Big cores do the work; the little cores mostly slow llama.cpp down.
    if (gpu) return 4;
    if (cores >= 8) return 5;
    if (cores >= 6) return 4;
    return (cores - 1).clamp(1, 4);
  }

  Future<void> unload({bool notify = true}) async {
    final c = _controller;
    _controller = null;
    loadedPath = '';
    backend = '';
    if (c != null) {
      try {
        await c.dispose();
      } catch (_) {}
    }
    if (notify) _set(LocalModelStatus.idle, 'No model loaded', p: 0);
  }

  /// Loads the saved model if nothing is loaded yet.
  Future<void> ensureLoaded() async {
    if (isReady) return;
    if (_loading != null) return _loading;
    final path = SettingsService.instance.localModelPath;
    if (path.isEmpty || !File(path).existsSync()) {
      throw StateError(
        'No on-device model selected. Open Settings → AI Provider → On-device and load one.',
      );
    }
    await load(path);
    if (!isReady) throw StateError(message);
  }

  /// Runs one chat completion on the loaded model. Calls are queued, since
  /// llama.cpp serves one generation at a time.
  Future<String> chat(
    List<Map<String, dynamic>> messages, {
    int maxTokens = 512,
    double temperature = 0.2,
    void Function(String token)? onToken,
  }) {
    final run = _queue.then(
      (_) => _chat(
        messages,
        maxTokens: maxTokens,
        temperature: temperature,
        onToken: onToken,
      ),
    );
    _queue = run.then((_) {}, onError: (_) {});
    return run;
  }

  Future<String> _chat(
    List<Map<String, dynamic>> messages, {
    required int maxTokens,
    required double temperature,
    void Function(String token)? onToken,
  }) async {
    await ensureLoaded();
    final controller = _controller!;
    final chatMessages = [
      for (final m in messages)
        ChatMessage(
          role: '${m['role'] ?? 'user'}',
          content: _textOf(m['content']),
        ),
    ];

    final buffer = StringBuffer();
    final done = Completer<String>();
    final sw = Stopwatch()..start();
    var tokens = 0;
    var firstTokenMs = 0;
    Timer? idle;
    StreamSubscription<String>? sub;

    void finish({String? error}) {
      if (done.isCompleted) return;
      idle?.cancel();
      sub?.cancel();
      if (tokens > 1 && firstTokenMs > 0) {
        final genMs = sw.elapsedMilliseconds - firstTokenMs;
        lastTokensPerSecond = genMs > 0 ? (tokens - 1) * 1000 / genMs : 0;
      }
      lastPromptMs = firstTokenMs;
      if (error != null) {
        done.completeError(StateError(error));
      } else {
        done.complete(_clean(buffer.toString()));
      }
    }

    // Prefill (reading the prompt) is the slow part on a phone.
    idle = Timer(const Duration(seconds: 120), () {
      unawaited(controller.stop().catchError((_) {}));
      finish(error: 'The on-device model did not answer within 2 minutes.');
    });

    final stream = controller.generateChat(
      messages: chatMessages,
      maxTokens: maxTokens,
      temperature: temperature,
      topP: 0.9,
      topK: 40,
      minP: 0.05,
      repeatPenalty: 1.05,
    );
    sub = stream.listen(
      (token) {
        if (tokens == 0) firstTokenMs = sw.elapsedMilliseconds;
        tokens++;
        buffer.write(token);
        onToken?.call(token);
        idle?.cancel();
        idle = Timer(const Duration(seconds: 30), () {
          unawaited(controller.stop().catchError((_) {}));
          finish();
        });
      },
      onError: (e) =>
          finish(error: 'On-device generation failed: ${_short(e)}'),
      onDone: () => finish(),
      cancelOnError: true,
    );
    return done.future;
  }

  /// Streams tokens (Chat mode typewriter effect).
  Stream<String> chatStream(
    List<Map<String, dynamic>> messages, {
    int maxTokens = 512,
    double temperature = 0.2,
  }) {
    final out = StreamController<String>();
    chat(
      messages,
      maxTokens: maxTokens,
      temperature: temperature,
      onToken: (t) {
        if (!out.isClosed) out.add(t);
      },
    ).then(
      (_) => out.close(),
      onError: (Object e) {
        out.addError(e);
        out.close();
      },
    );
    return out.stream;
  }

  Future<void> stop() async {
    try {
      await _controller?.stop();
    } catch (_) {}
  }

  static String _textOf(dynamic content) {
    if (content is String) return content;
    if (content is List) {
      return content
          .whereType<Map>()
          .where((p) => p['type'] == 'text')
          .map((p) => '${p['text']}')
          .join('\n');
    }
    return '$content';
  }

  /// Drops reasoning blocks and chat-template leftovers.
  static String _clean(String text) {
    var t = text.replaceAll(RegExp(r'<think>[\s\S]*?</think>'), '');
    for (final stop in [
      '<|im_end|>',
      '<|endoftext|>',
      '<end_of_turn>',
      '<|eot_id|>',
    ]) {
      final i = t.indexOf(stop);
      if (i >= 0) t = t.substring(0, i);
    }
    return t.trim();
  }

  static String _mb(int bytes) => bytes >= 1 << 30
      ? '${(bytes / (1 << 30)).toStringAsFixed(2)} GB'
      : '${(bytes / (1 << 20)).toStringAsFixed(0)} MB';

  static String _short(Object e) {
    final s = '$e'.replaceFirst('Exception: ', '');
    return s.length > 160 ? '${s.substring(0, 160)}…' : s;
  }
}

class _Cancelled implements Exception {
  const _Cancelled();
}
