# private-agent-offline

A 1.5B model I trained to control an Android phone with no internet. It reads a list of what is on the screen and replies with the next action, such as a tap, some text or a scroll.

The app from the video is not in this repo yet.

## Download

Get `private-agent-qwen2.5-1.5b-Q4_K_M.gguf` (986 MB) from the [releases page](https://github.com/orailnoor/private-agent-offline/releases). It runs in llama.cpp and apps built on it.

SHA-256: `49b6219c1632169abcbc4cb291e419bb33596ff3b79a5cc67198287360d01465`

The model expects one exact prompt format. See [FORMAT.md](FORMAT.md).

## How it was trained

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

- [Qwen2.5](https://huggingface.co/Qwen/Qwen2.5-1.5B-Instruct) by the Qwen team
- [AndroidControl](https://github.com/google-research/google-research/tree/master/android_control) by Google Research
- [llama.cpp](https://github.com/ggml-org/llama.cpp)

The model is a modified version of Qwen2.5-1.5B-Instruct and is shared under the [Apache 2.0 license](MODEL_LICENSE).
