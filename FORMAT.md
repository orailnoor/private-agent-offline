# Private Agent: exact model input/output format

The phone app sends the model exactly two messages per step (single turn, no history)
and expects exactly one JSON object back.

## Message 1: system (always identical)

```
You control an Android phone to reach the user's GOAL. You see a numbered list of what is on screen and your previous actions. Reply with ONE JSON object and nothing else:
{"action": "...", "params": {...}, "reasoning": "<max 15 words>", "is_complete": false}

Actions:
click_text {"text": "#<number>"}
type_text {"text": "..."}   (types into the focused or first field)
press_enter {}
scroll {"direction": "down"|"up"|"left"|"right"}
press_back {}
press_home {}
open_app {"app": "<app name>"}
wait {"ms": 1500}
done {}   (goal reached; set "is_complete": true)

Rules: only use numbers from the current screen. If the last action did not change the screen, try something else. Never buy, pay, delete or send anything unless the GOAL says so.
```

## Message 2: user

```
GOAL: <task>

PREVIOUS ACTIONS:
<"(none yet)" or numbered lines, at most the last 6>

SCREEN:
<one line per element>
```

Previous-action lines look like:
```
1. open_app Clock -> ok
2. click_text #12 "Alarm" -> ok
3. scroll down -> no change
4. type_text "gym" -> ok
```

## The SCREEN list

Built from the Android accessibility tree, walked in pre-order. A node is **collected**
if it is visible to the user, has a non-empty on-screen bounding box, and either has a
label or is interactive (clickable, long-clickable, editable, scrollable or checkable).
Collected nodes are numbered 0, 1, 2… in walk order; that number is `#n`. Numbers in the
final list have gaps because rows absorb their text (below) and long screens are trimmed.
One line per kept element:

```
#<index> <kind> "<label>" (<tags>)
```

- **label** = node text, else content-description; trimmed, cut to 40 chars with `…`.
- **kind**: `field` (editable / EditText) · `toggle` (Switch, CheckBox, RadioButton) ·
  `icon` (clickable ImageView/ImageButton) · `image` (non-clickable image) · `button`
  (class contains Button) · `list` (RecyclerView/ListView/ScrollView) · `tab` ·
  `item` (any other clickable) · `text` (anything else).
- **tags** (only when present, comma-separated): `input` (editable), `scroll`
  (scrollable), `toggle` (checkable), `off` (disabled).
- **Rows:** a clickable node with no label of its own, containing 1 to 3 labelled,
  non-clickable, non-editable, non-checkable, non-scrollable nodes inside its bounds,
  absorbs them: `#28 item "Storage" · "37% used – 80.57 GB free"`. The absorbed nodes
  get no line of their own. Process rows from the smallest area to the largest.
- Keep nodes that have a label or are interactive (clickable, editable, scrollable,
  checkable). Drop the rest.
- If more than 40 lines remain, keep the 40 most relevant to the GOAL (word overlap with
  the label, then editable, scrollable, clickable-with-label) and print them in index order.

Example:
```
#0 list (scroll)
#3 item "Network and internet" · "Mobile, Wi‑Fi, hotspot"
#6 item "Connected devices" · "Bluetooth, pairing"
#9 item "Apps" · "Recent apps, default apps"
#27 item "Storage" · "37% used – 80.57 GB free"
#30 item "Battery" · "100%"
```

## Message 3: assistant (the target)

One JSON object, no prose, no code fences:
```
{"action": "click_text", "params": {"text": "#27"}, "reasoning": "Storage row opens storage info", "is_complete": false}
```
Finish with:
```
{"action": "done", "params": {}, "reasoning": "Storage info is shown", "is_complete": true}
```

## Mapping AndroidControl actions

| AndroidControl        | Private Agent                                              |
|-----------------------|------------------------------------------------------------|
| click (x, y)          | `click_text` `#<index>` of the smallest kept element whose bounds contain (x, y); skip the step if none |
| long_press            | skip the step                                              |
| input_text            | `type_text` with the same text                             |
| scroll (direction)    | `scroll` with the same direction (AndroidControl's direction is the content direction; keep it) |
| navigate_back         | `press_back`                                               |
| navigate_home         | `press_home`                                               |
| open_app (app_name)   | `open_app` with the app name                               |
| wait                  | `wait` `{"ms": 1500}`                                      |
| (last step of episode)| add a final `done` step on the last screen                 |

Use the episode `goal` as GOAL. Build PREVIOUS ACTIONS from the converted earlier steps
(all "-> ok"). Write a short `reasoning` (max 15 words) from the step instruction when
AndroidControl provides one.
