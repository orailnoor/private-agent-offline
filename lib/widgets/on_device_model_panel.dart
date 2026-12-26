import 'dart:io';

import 'package:flutter/material.dart';

import '../services/local_model_service.dart';
import '../services/settings_service.dart';
import 'glass_widgets.dart';

/// Settings panel for the on-device provider: download, import, load and
/// test GGUF models that run inside the app.
class OnDeviceModelPanel extends StatefulWidget {
  const OnDeviceModelPanel({super.key});

  @override
  State<OnDeviceModelPanel> createState() => _OnDeviceModelPanelState();
}

class _OnDeviceModelPanelState extends State<OnDeviceModelPanel> {
  final _local = LocalModelService.instance;
  final _settings = SettingsService.instance;
  List<File> _files = [];
  String _testResult = '';
  bool _testing = false;

  @override
  void initState() {
    super.initState();
    _local.addListener(_changed);
    _refresh();
  }

  @override
  void dispose() {
    _local.removeListener(_changed);
    super.dispose();
  }

  void _changed() {
    if (!mounted) return;
    // A finished download or import adds a file.
    if (!_local.isBusy) _refresh();
    setState(() {});
  }

  Future<void> _refresh() async {
    final files = await _local.listModels();
    if (mounted) setState(() => _files = files);
  }

  Future<void> _downloadAndLoad(String url, {String? fileName}) async {
    final path = await _local.download(url, fileName: fileName);
    if (path != null) await _local.load(path);
  }

  Future<void> _import() async {
    final path = await _local.importFromPicker();
    if (path != null) await _local.load(path);
  }

  Future<void> _downloadFromUrl() async {
    final controller = TextEditingController();
    final url = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Download a GGUF model'),
        content: TextField(
          controller: controller,
          autofocus: true,
          keyboardType: TextInputType.url,
          decoration: const InputDecoration(
            hintText: 'https://huggingface.co/…/model-Q4_K_M.gguf',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, controller.text.trim()),
            child: const Text('Download'),
          ),
        ],
      ),
    );
    if (url == null || url.isEmpty) return;
    final clean = url.replaceFirst('/blob/', '/resolve/').split('?').first;
    await _downloadAndLoad(clean);
  }

  Future<void> _test() async {
    setState(() {
      _testing = true;
      _testResult = '';
    });
    try {
      final reply = await _local.chat(
        [
          {
            'role': 'system',
            'content':
                'You control an Android phone. Reply with ONLY one JSON object.',
          },
          {
            'role': 'user',
            'content':
                'GOAL: turn on wifi\n\nSCREEN:\n#0 text "Network & internet"\n#1 text "Connected devices"\n#2 text "Apps"',
          },
        ],
        maxTokens: 96,
        temperature: 0.1,
      );
      _testResult =
          '$reply\n\n'
          'Prompt read in ${(_local.lastPromptMs / 1000).toStringAsFixed(1)}s, '
          '${_local.lastTokensPerSecond.toStringAsFixed(1)} tokens/s';
    } catch (e) {
      _testResult = 'Failed: $e';
    }
    if (mounted) setState(() => _testing = false);
  }

  String _size(int bytes) => bytes >= 1 << 30
      ? '${(bytes / (1 << 30)).toStringAsFixed(2)} GB'
      : '${(bytes / (1 << 20)).toStringAsFixed(0)} MB';

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final accent = theme.colorScheme.primary;
    final busy = _local.isBusy;
    final have = _files.map((f) => f.path.split('/').last).toSet();

    final statusColor = switch (_local.status) {
      LocalModelStatus.ready => Colors.greenAccent.shade400,
      LocalModelStatus.error => Colors.redAccent,
      LocalModelStatus.idle => theme.colorScheme.onSurfaceVariant,
      _ => accent,
    };

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(
              _local.isReady ? Icons.memory_rounded : Icons.cloud_off_rounded,
              color: statusColor,
              size: 20,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                _local.message,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: statusColor,
                ),
              ),
            ),
            if (_local.status == LocalModelStatus.downloading)
              TextButton(
                onPressed: _local.cancelDownload,
                child: const Text('Pause'),
              ),
          ],
        ),
        if (busy) ...[
          const SizedBox(height: 8),
          ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: LinearProgressIndicator(
              value: _local.progress > 0 ? _local.progress : null,
              minHeight: 4,
            ),
          ),
        ],
        const SizedBox(height: 4),
        const Text(
          'Runs a GGUF model inside this app with llama.cpp. Works with no internet. '
          'Agent tasks use Compact Mode automatically.',
          style: TextStyle(fontSize: 11, height: 1.35),
        ),
        const SizedBox(height: 14),
        const Text(
          'Models on this phone',
          style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 6),
        if (_files.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 6),
            child: Text(
              'None yet. Download one below or import a .gguf file.',
              style: TextStyle(fontSize: 11.5),
            ),
          ),
        for (final file in _files) _modelRow(file, accent, busy),
        const SizedBox(height: 14),
        const Text(
          'Download',
          style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 6),
        for (final p in LocalModelService.presets)
          if (!have.contains(p.fileName)) _presetRow(p, accent, busy),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            GlassPill(
              icon: const Icon(Icons.folder_open_rounded, size: 14),
              label: 'Import .gguf file',
              onTap: busy ? null : _import,
            ),
            GlassPill(
              icon: const Icon(Icons.link_rounded, size: 14),
              label: 'Download from URL',
              onTap: busy ? null : _downloadFromUrl,
            ),
          ],
        ),
        const SizedBox(height: 14),
        GlassSwitchTile(
          title: 'Use GPU (Vulkan)',
          subtitle:
              'Off is usually faster and steadier on phones. Reload the model after changing.',
          icon: Icons.bolt_rounded,
          value: _settings.localUseGpu,
          onChanged: (v) => _settings.setLocalUseGpu(v),
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            const Text('Context', style: TextStyle(fontSize: 12.5)),
            const SizedBox(width: 10),
            for (final n in const [2048, 4096, 8192]) ...[
              GlassPill(
                label: '${n ~/ 1024}K',
                isSelected: _settings.localContextSize == n,
                onTap: () => _settings.setLocalContextSize(n),
              ),
              const SizedBox(width: 6),
            ],
          ],
        ),
        if (_local.isReady) ...[
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: _testing ? null : _test,
                  icon: _testing
                      ? const SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.play_arrow_rounded, size: 18),
                  label: const Text('Test model'),
                ),
              ),
              const SizedBox(width: 8),
              OutlinedButton(
                onPressed: _testing ? null : () => _local.unload(),
                child: const Text('Unload'),
              ),
            ],
          ),
          if (_testResult.isNotEmpty)
            Container(
              width: double.infinity,
              margin: const EdgeInsets.only(top: 10),
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: accent.withValues(alpha: 0.06),
                borderRadius: BorderRadius.circular(12),
              ),
              child: SelectableText(
                _testResult,
                style: const TextStyle(fontSize: 11.5, fontFamily: 'monospace'),
              ),
            ),
        ],
      ],
    );
  }

  Widget _modelRow(File file, Color accent, bool busy) {
    final name = file.path.split('/').last;
    final loaded = _local.loadedPath == file.path;
    final selected = _settings.localModelPath == file.path;
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 3),
      padding: const EdgeInsets.fromLTRB(12, 8, 4, 8),
      decoration: BoxDecoration(
        color: accent.withValues(alpha: loaded ? 0.12 : 0.04),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: accent.withValues(alpha: loaded ? 0.5 : 0.12),
        ),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  name,
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                Text(
                  loaded
                      ? '${_size(file.lengthSync())} · running on ${_local.backend}'
                      : '${_size(file.lengthSync())}${selected ? ' · selected' : ''}',
                  style: const TextStyle(fontSize: 11),
                ),
              ],
            ),
          ),
          if (loaded)
            Icon(Icons.check_circle_rounded, color: accent, size: 20)
          else
            TextButton(
              onPressed: busy ? null : () => _local.load(file.path),
              child: const Text('Load'),
            ),
          IconButton(
            tooltip: 'Delete',
            icon: const Icon(Icons.delete_outline_rounded, size: 18),
            onPressed: busy
                ? null
                : () async {
                    final ok = await showDialog<bool>(
                      context: context,
                      builder: (ctx) => AlertDialog(
                        title: const Text('Delete model?'),
                        content: Text('$name will be removed from this phone.'),
                        actions: [
                          TextButton(
                            onPressed: () => Navigator.pop(ctx, false),
                            child: const Text('Cancel'),
                          ),
                          FilledButton(
                            onPressed: () => Navigator.pop(ctx, true),
                            child: const Text('Delete'),
                          ),
                        ],
                      ),
                    );
                    if (ok == true) {
                      await _local.deleteModel(file.path);
                      await _refresh();
                    }
                  },
          ),
        ],
      ),
    );
  }

  Widget _presetRow(LocalModelPreset p, Color accent, bool busy) {
    final downloading = _local.downloadingName == p.fileName;
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 3),
      padding: const EdgeInsets.fromLTRB(12, 8, 4, 8),
      decoration: BoxDecoration(
        color: accent.withValues(alpha: 0.03),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: accent.withValues(alpha: 0.10)),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${p.name} · ${_size(p.bytes)}',
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                Text(p.note, style: const TextStyle(fontSize: 11)),
              ],
            ),
          ),
          TextButton(
            onPressed: busy && !downloading
                ? null
                : downloading
                ? _local.cancelDownload
                : () => _downloadAndLoad(p.url, fileName: p.fileName),
            child: Text(downloading ? 'Pause' : 'Get'),
          ),
        ],
      ),
    );
  }
}
