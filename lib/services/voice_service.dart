import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:permission_handler/permission_handler.dart';

import 'edge_tts_service.dart';
import 'settings_service.dart';

/// Voice interaction: native continuous speech-to-text for commands,
/// and high-quality studio text-to-speech for vocal responses.
class VoiceService {
  VoiceService._() {
    _initNativeSpeechChannel();
  }
  static final VoiceService instance = VoiceService._();

  static const MethodChannel _nativeSpeechChannel =
      MethodChannel('com.privateagent/speech');
  final FlutterTts _tts = FlutterTts();

  bool _speechReady = false;
  bool _ttsReady = false;
  bool _listening = false;
  Completer<void>? _speakCompleter;
  DateTime? _neuralVoiceRetryAt;
  int _speakGeneration = 0;

  final ValueNotifier<bool> isSpeaking = ValueNotifier<bool>(false);
  final ValueNotifier<double> soundLevel = ValueNotifier<double>(0.0);
  final ValueNotifier<bool> listeningNotifier = ValueNotifier<bool>(false);

  void Function(bool isListening)? onListeningChanged;
  void Function(String status)? onSpeechStatus;
  void Function(String words, bool isFinal, List<String> candidates)? onSpeechResult;

  /// Handler owned by the continuous (Always-On / Code Black) listener. One-shot
  /// listeners (chat mic, translator, tap-to-talk) borrow [onSpeechResult] and it is
  /// handed back here when their utterance finishes, so they can't steal it for good.
  void Function(String words, bool isFinal, List<String> candidates)? _continuousHandler;
  bool _oneShotActive = false;

  /// True only while a one-shot listen (chat mic, translator, tap-to-talk) is running.
  /// Unlike [listeningNotifier] it stays false while Always-On listens in the background,
  /// so a mic button can show its own state.
  final ValueNotifier<bool> oneShotListening = ValueNotifier<bool>(false);

  void _releaseOneShot() {
    if (!_oneShotActive) return;
    _oneShotActive = false;
    oneShotListening.value = false;
    onSpeechResult = _continuousHandler;
  }

  bool get isListening => _listening;
  bool get isAvailable => _speechReady;

  void _initNativeSpeechChannel() {
    _nativeSpeechChannel.setMethodCallHandler((call) async {
      switch (call.method) {
        case 'onSpeechResult':
          final args = call.arguments as Map?;
          final text = (args?['text'] ?? '').toString();
          final isFinal = args?['isFinal'] == true;
          final candidates = (args?['candidates'] as List?)
                  ?.map((e) => e.toString())
                  .toList() ??
              (text.isNotEmpty ? [text] : <String>[]);
          // Echo guard: results that arrive while Jarvis is talking are almost always
          // the mic transcribing Jarvis's own voice (e.g. "good evening" from the
          // greeting), which then got executed as a command.
          if (isSpeaking.value) {
            debugPrint('[VoiceService] Ignoring speech result during TTS: "$text"');
            break;
          }
          if (text.isNotEmpty || candidates.isNotEmpty) {
            onSpeechResult?.call(text, isFinal, candidates);
          }
          if (isFinal) _releaseOneShot();
          break;
        case 'onSpeechStatus':
          final status = call.arguments.toString();
          onSpeechStatus?.call(status);
          if (status == 'listening') {
            _listening = true;
            listeningNotifier.value = true;
            onListeningChanged?.call(true);
          } else if (status == 'oneShotEnded') {
            // A one-shot listen finished while Always-On keeps running underneath.
            _releaseOneShot();
          } else if (status == 'notListening') {
            _releaseOneShot();
            _listening = false;
            listeningNotifier.value = false;
            onListeningChanged?.call(false);
          }
          break;
        case 'onSoundLevel':
          final level = (call.arguments as num?)?.toDouble() ?? 0.0;
          soundLevel.value = level;
          break;
      }
    });
  }

  Future<bool> _ensureMicPermission() async {
    try {
      final status = await Permission.microphone.request();
      return status.isGranted;
    } catch (_) {
      // Gracefully allow mock/headless testing environments where permission channel is unmocked
      return true;
    }
  }

  Future<bool> initSpeech() async {
    if (_speechReady) return true;
    final hasMic = await _ensureMicPermission();
    if (!hasMic) return false;
    try {
      await _nativeSpeechChannel.invokeMethod<bool>('isAvailable');
    } catch (_) {}
    _speechReady = true;
    return true;
  }

  Future<void> initTts({String? voiceProfile}) async {
    final profile = voiceProfile ?? SettingsService.instance.jarvisVoice;
    try {
      switch (profile) {
        case 'friday':
          await _tts.setLanguage('en-IE');
          await _tts.setPitch(1.05);
          await _tts.setSpeechRate(0.52);
          break;
        case 'stark':
          await _tts.setLanguage('en-US');
          await _tts.setPitch(0.95);
          await _tts.setSpeechRate(0.55);
          break;
        case 'kip':
          await _tts.setLanguage('en-GB');
          await _tts.setPitch(0.78);
          await _tts.setSpeechRate(0.48);
          break;
        case 'cortana':
          await _tts.setLanguage('en-US');
          await _tts.setPitch(1.10);
          await _tts.setSpeechRate(0.52);
          break;
        case 'paul':
        default:
          await _tts.setLanguage('en-GB');
          await _tts.setPitch(0.86);
          await _tts.setSpeechRate(0.48);

          try {
            final dynamic voices = await _tts.getVoices;
            if (voices is List && voices.isNotEmpty) {
              for (final v in voices) {
                if (v is Map) {
                  final name = (v['name'] ?? '').toString().toLowerCase();
                  final locale = (v['locale'] ?? '').toString().toLowerCase();
                  if (locale.contains('en-gb') || locale.contains('en_gb')) {
                    if (name.contains('gbd') ||
                        name.contains('gbb') ||
                        name.contains('male') ||
                        name.contains('-r-') ||
                        name.contains('language') && name.contains('b')) {
                      await _tts.setVoice({
                        'name': v['name'].toString(),
                        'locale': v['locale'].toString(),
                      });
                      break;
                    }
                  }
                }
              }
            }
          } catch (_) {}
          break;
      }

      await _tts.awaitSpeakCompletion(true);

      _tts.setStartHandler(() {
        isSpeaking.value = true;
      });
      _tts.setCompletionHandler(() {
        isSpeaking.value = false;
        if (_speakCompleter != null && !_speakCompleter!.isCompleted) {
          _speakCompleter!.complete();
        }
      });
      _tts.setErrorHandler((_) {
        isSpeaking.value = false;
        if (_speakCompleter != null && !_speakCompleter!.isCompleted) {
          _speakCompleter!.complete();
        }
      });
      _tts.setCancelHandler(() {
        isSpeaking.value = false;
        if (_speakCompleter != null && !_speakCompleter!.isCompleted) {
          _speakCompleter!.complete();
        }
      });

      _ttsReady = true;
    } catch (_) {
      try {
        await _tts.setLanguage('en-US');
        _ttsReady = true;
      } catch (_) {
        _ttsReady = false;
      }
    }
  }

  /// Forces re-initialization of TTS with a new voice profile.
  Future<void> reconfigureVoice([String? profile]) async {
    _ttsReady = false;
    await initTts(voiceProfile: profile);
  }

  /// Starts native speech recognition.
  /// [onResult] receives primary recognized words, isFinal, and N-best candidates.
  Future<bool> startListening({
    required void Function(String words, bool isFinal, List<String> candidates) onResult,
    bool continuous = false,
    bool manual = false,
  }) async {
    if (!await initSpeech()) return false;
    if (continuous && !manual) {
      _continuousHandler = onResult;
      _oneShotActive = false;
    } else {
      // Mark the one-shot before interrupting TTS, so code resuming after the
      // interrupted speak() already sees that the user has the mic.
      _oneShotActive = true;
      oneShotListening.value = true;
      // The user tapped a mic: they want to talk now. Native refuses to listen while
      // TTS is active, which left the mic stuck "on" behind a long Jarvis reply.
      await stopSpeaking();
    }
    onSpeechResult = onResult;
    if (_listening && continuous && !manual) {
      return true;
    }
    try {
      await _nativeSpeechChannel.invokeMethod('startListening', {
        'continuous': continuous,
        'manual': manual,
      });
      _listening = true;
      listeningNotifier.value = true;
      onListeningChanged?.call(true);
      return true;
    } catch (e) {
      debugPrint('[VoiceService] startListening error: $e');
      _releaseOneShot();
      _listening = false;
      listeningNotifier.value = false;
      onListeningChanged?.call(false);
      return false;
    }
  }

  /// Notifies the native audio engine that media/music playback has started
  /// so that speech recognition yields audio focus to YouTube/Spotify.
  Future<void> notifyMediaPlaybackStarted({Duration duration = const Duration(seconds: 45)}) async {
    try {
      await _nativeSpeechChannel.invokeMethod('notifyMediaStarted', {
        'durationMs': duration.inMilliseconds,
      });
    } catch (_) {}
  }

  /// Stops speech recognition immediately.
  Future<void> stopListening() async {
    _oneShotActive = false;
    oneShotListening.value = false;
    _continuousHandler = null;
    onSpeechResult = null;
    _listening = false;
    listeningNotifier.value = false;
    onListeningChanged?.call(false);
    try {
      await _nativeSpeechChannel.invokeMethod('stopListening');
    } catch (_) {}
  }

  /// Sanitizes text so speech synthesizers pronounce acronyms like Jarvis naturally
  /// instead of spelling out letters like "J dot A dot R dot V dot I dot S".
  String sanitizeForSpeech(String text) {
    return text
        .replaceAll(RegExp(r'J\.A\.R\.V\.I\.S\.?', caseSensitive: false), 'Jarvis')
        .replaceAll(RegExp(r'\bJ\.A\.R\.V\.I\.S\b', caseSensitive: false), 'Jarvis')
        .replaceAll(RegExp(r'J\s*\.\s*A\s*\.\s*R\s*\.\s*V\s*\.\s*I\s*\.\s*S\.?', caseSensitive: false), 'Jarvis')
        .replaceAll(RegExp(r'\bJARVIS\b'), 'Jarvis')
        .replaceAll('*', '')
        .replaceAll('#', '')
        .replaceAll('`', '')
        .replaceAll(RegExp(r'[\r\n]+'), ' ')
        .trim();
  }

  Future<void> speak(String text) async {
    final clean = sanitizeForSpeech(text);
    if (clean.isEmpty) return;
    debugPrint('[VoiceService] Speaking (${clean.length} chars): '
        '${clean.length > 90 ? '${clean.substring(0, 90)}…' : clean}');

    await stopSpeaking();
    final generation = _speakGeneration;
    isSpeaking.value = true;
    try {
      await _nativeSpeechChannel.invokeMethod('setTtsActive', {'active': true});
    } catch (_) {}

    try {
      // 1. Try Ultra-Realistic Studio Neural Voice if enabled. If it recently failed
      //    (its synthesis can hang 7s before timing out), skip it for a while so a
      //    conversation doesn't get a long silence before every reply.
      final neuralCoolingDown = _neuralVoiceRetryAt != null &&
          DateTime.now().isBefore(_neuralVoiceRetryAt!);
      if (SettingsService.instance.useNeuralVoice && !neuralCoolingDown) {
        var played = false;
        try {
          played = await EdgeTtsService.instance.speak(clean);
        } catch (e) {
          debugPrint('[VoiceService] Neural voice error, falling back to local TTS: $e');
        }
        if (played) {
          final synth = EdgeTtsService.instance.lastSynthesisTime;
          debugPrint('[VoiceService] Neural voice synthesis took ${synth.inMilliseconds}ms');
          if (synth > const Duration(seconds: 3)) {
            // It worked, but the user waited in silence first. Conversation needs
            // replies to start right away, so use the instant device voice for a while.
            _neuralVoiceRetryAt = DateTime.now().add(const Duration(minutes: 5));
            debugPrint('[VoiceService] Neural voice slow (${synth.inMilliseconds}ms); '
                'using device voice for 5 minutes.');
          } else {
            _neuralVoiceRetryAt = null;
          }
          return;
        }
        // Interrupted by stopSpeaking() (a tap or a newer reply), not a failure.
        if (generation != _speakGeneration || !isSpeaking.value) return;
        _neuralVoiceRetryAt = DateTime.now().add(const Duration(minutes: 5));
        debugPrint('[VoiceService] Neural voice failed; using device voice for 5 minutes.');
      }

      // 2. Fall back to local FlutterTts (offline safe)
      await initTts();
      if (!_ttsReady || generation != _speakGeneration) {
        return;
      }
      try {
        _speakCompleter = Completer<void>();
        await _tts.speak(clean);
        // Wait for audio synthesis and speaker playback to finish completely
        await _speakCompleter?.future;
      } catch (_) {
      } finally {
        _speakCompleter = null;
      }
    } finally {
      isSpeaking.value = false;
      await Future.delayed(const Duration(milliseconds: 350));
      try {
        await _nativeSpeechChannel.invokeMethod('setTtsActive', {'active': false});
      } catch (_) {}
    }
  }

  Future<void> stopSpeaking() async {
    // Mark the interruption *before* stopping playback: the neural player returns
    // "not played" as soon as it's stopped, and speak() used to read that as a
    // failure and re-speak the whole answer with the device voice.
    _speakGeneration++;
    try {
      await EdgeTtsService.instance.stop();
      await _tts.stop();
      isSpeaking.value = false;
      if (_speakCompleter != null && !_speakCompleter!.isCompleted) {
        _speakCompleter!.complete();
      }
      try {
        await _nativeSpeechChannel.invokeMethod('setTtsActive', {'active': false});
      } catch (_) {}
    } catch (_) {}
  }
}
