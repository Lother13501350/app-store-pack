# Writing a flow

A flow is one thing a user does in the app, as JSON. `scripts/asp shoot` performs it on a device and records the
screen. Keep flows in the app's repository, in `AppStorePack/flows/<id>.json`.

```json
{
  "id": "add-entry",
  "title": "Add an entry and see it in the list",
  "bundleId": "com.example.app",
  "launch": { "arguments": ["-demo"], "environment": {} },
  "alertButtons": ["Allow", "OK"],
  "steps": [
    { "wait": { "id": "list" } },
    { "shot": "list" },
    { "mark": "start" },
    { "tap": { "id": "add" } },
    { "type": "Lunch", "into": { "id": "name" } },
    { "tap": "Save" },
    { "waitGone": { "id": "name" } },
    { "hold": 2 }
  ]
}
```

`alertButtons` are pressed when the system shows an alert over the app.

## Steps

| Step | What it does |
| --- | --- |
| `{ "tap": target }`, `{ "doubleTap": target }` | Touches the middle of an element. Waits up to 10 s for it. |
| `{ "press": target, "seconds": 1 }` | Long press. |
| `{ "type": "text", "into": target }` | Types letter by letter. `into` is optional; it taps the field first. |
| `{ "swipe": "up", "on": target }` | `up`, `down`, `left` or `right`. Without `on`, the whole screen. |
| `{ "scrollTo": target, "direction": "up" }` | Swipes until the element can be touched. |
| `{ "drag": target, "to": target, "seconds": 0.6 }` | Drags one thing onto another. |
| `{ "wait": target, "timeout": 10 }`, `{ "waitGone": target }` | Waits for something to appear or go away. |
| `{ "hold": 1.5 }` | Does nothing, so that the viewer can look. |
| `{ "mark": "name" }` | Names this moment. The take records its time in the video. |
| `{ "shot": "name" }` | Keeps a full-resolution screenshot. |
| `{ "inspect": "name" }` | Keeps the element tree and a picture. |

A misspelt key is refused before the app starts.

## Targets

- `"Save"`: an element whose identifier or label is exactly this.
- `{ "id": "save" }`: an accessibility identifier. Use this whenever there is one; it is the same in every language.
- `{ "label": "Save" }` or `{ "contains": "Sav" }`: the text a person reads. It breaks when the language changes.
- Add `"kind"` (`button`, `cell`, `textField` …) or `"index"` (from 0) when several match.
- Add `"offset": [0, 70]` to touch that many points right of and below the element's middle, for something drawn beside
  it that is no element itself.
- `{ "x": 0.5, "y": 0.9 }`: a place on the screen, as fractions. The last resort, for canvases and games.

## Finding out what is there

```sh
scripts/asp inspect com.example.app --arguments "-demo"
```

opens the app and writes the elements on its first screen, with a picture. When a flow stops, the same two files
are written for the screen it stopped on, so read `inspect-failure.txt` before changing the flow.

## Pace

Viewers need time to read. Hold about a second after the app opens and two after the result appears. Wait for an
element instead of holding for a guessed time.
