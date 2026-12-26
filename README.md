# private-agent-offline

An Android app that controls your phone with AI and no internet, plus the 1.5B model I trained for it. The app reads what is on the screen, the model picks the next action, and the app taps, types or scrolls for you.

## Download the app

Get `private-agent-offline-1.0.0-beta.apk` from the [releases page](https://github.com/orailnoor/private-agent-offline/releases). You need a 64-bit ARM phone with Android 9 or newer.

This is a beta. This build has not been tested on a phone yet, so please open an issue if something breaks.

## Use it

1. Install the app, then download the model below to your phone.
2. In the app, open Settings and choose "On-device (offline)".
3. Tap "Import .gguf file", pick the model and load it.
4. Turn on the accessibility service when the app asks. It needs this to read the screen and tap.
5. Type or say a task.

You can also use a cloud model with your own API key, or send tasks through a Telegram bot.

## Download the model

Get `private-agent-qwen2.5-1.5b-Q4_K_M.gguf` (986 MB) from the [releases page](https://github.com/orailnoor/private-agent-offline/releases). It runs in llama.cpp and apps built on it.

SHA-256: `49b6219c1632169abcbc4cb291e419bb33596ff3b79a5cc67198287360d01465`

The model expects one exact prompt format. See [FORMAT.md](FORMAT.md).

## Build it yourself

You need Flutter with Dart 3.12.2 or newer, the Android SDK and NDK, and a 64-bit ARM phone with Android 9 or newer.

```bash
git clone https://github.com/orailnoor/private-agent-offline.git
cd private-agent-offline
flutter pub get
flutter build apk --release --target-platform android-arm64
```

## How the model was trained

- Base model: Qwen2.5-1.5B-Instruct
- Data: part of Google's AndroidControl dataset, plus 489 steps recorded on my own phone with a larger model as the teacher
- Training: LoRA on one NVIDIA A100, using a pipeline built with Abacus AI Agent

My phone recordings are not published because they show my own screens.

## Results

| 600 unseen steps | Before | After |
| --- | --- | --- |
| Valid reply format | 89% | 100% |
| Right type of action | 21% | 68% |
| Right item tapped | 1% | 32% |

More detail is in [RESULTS.md](RESULTS.md).

## Limits

- It picks the wrong item more often than the right one, so expect it to need several tries.
- Going back got worse after training.
- It sometimes says a task is done when it is not.
- Watch it while it runs, and do not use it for payments, deleting things or anything you cannot undo.

## Credits

- Abuzar, who built the original app
- [Qwen2.5](https://huggingface.co/Qwen/Qwen2.5-1.5B-Instruct) by the Qwen team
- [AndroidControl](https://github.com/google-research/google-research/tree/master/android_control) by Google Research
- [llama.cpp](https://github.com/ggml-org/llama.cpp)

The model is a modified version of Qwen2.5-1.5B-Instruct and is shared under the [Apache 2.0 license](MODEL_LICENSE).
