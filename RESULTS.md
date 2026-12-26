# Results

600 steps from the AndroidControl test set, run with llama.cpp. No steps from my own phone were in this test.

## Overall

| metric | stock | finetuned |
|---|---|---|
| n | 600 | 600 |
| valid_json_% | 89.17 | 100.0 |
| action_acc_% | 20.67 | 67.67 |
| target_acc_%(click steps) | 1.0 | 31.67 |
| exact_match_% | 4.33 | 34.17 |
| strict_exact_% | 0.0 | 7.33 |

Action accuracy means the right type of action. Target accuracy means the right item was tapped.

## Right type of action, by action (%)

| ref action | stock | finetuned |
|---|---|---|
| click_text | 28.33 | 91.67 |
| done | 0.0 | 49.49 |
| open_app | 55.26 | 84.21 |
| press_back | 33.33 | 8.33 |
| scroll | 2.86 | 25.71 |
| type_text | 32.43 | 54.05 |
| wait | 0.0 | 25.0 |
