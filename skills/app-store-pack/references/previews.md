# Cutting the App Preview

`scripts/asp preview` cuts 15 to 30 seconds from your takes, lays captions you design over them, adds sound, and writes
a file App Store Connect accepts, once per language.

`examples/Crumb/AppStorePack/previews/` in this skill's repository is a finished one.

## Before cutting

1. The film plays by itself, without sound, while people scroll past. What only this app does has to be on screen within
   the first three seconds.
2. Pick one thing a user gets done, from start to end, then at most two or three more screens. Write it as a list: what
   is seen, and the one line said over it. Show that list to the user before cutting.
3. Put marks in the flow where you will want to cut, and shoot again if one is missing. Marks are free.

Apple only takes footage of the app itself: no hands, no devices, no scenes from elsewhere. Captions may be laid over
it. Don't mention prices or other platforms, and show nobody's real data.

## The edit

`AppStorePack/previews/main.json`. One file is one film; Apple takes up to three per language.

```json
{
  "clips": [
    { "take": "print-lunch", "from": "open-2", "to": "open", "caption": "receipt" },
    { "take": "print-lunch", "from": "open", "to": "printed", "pause": 0.15, "speed": 1.3, "caption": "print",
      "sounds": [{ "file": "sound/printer.m4a", "at": "printed-1.2", "volume": 0.7 }] },
    { "take": "where-it-went", "from": "change after breakdown", "to": "week", "pause": 0, "hold": 1.7 }
  ],
  "poster": "printed",
  "music": { "file": "sound/music.m4a", "volume": 0.8 }
}
```

A moment is a mark, a mark with seconds added (`printed+0.5`), `start`, `end`, or seconds in the take. The marks are at
other seconds in every language, so cut on marks, not on numbers. After a tap, an app takes a different time to answer
in every take: `change after breakdown` is when another screen really shows.

| Key | What it does |
|---|---|
| `pause` | The longest the picture may stand still, in seconds. The tool taps more slowly than a person; `0.15` makes typing look natural, `0` leaves only movement. |
| `speed` | 1.5 is half as fast again. Above 2 looks rushed. |
| `hold` | How long the last frame stays, for reading. |
| `dissolve` | Seconds to come in over the clip before. Cuts are better nearly always. |
| `zoom`, `focus` | `[1, 1.1]` moves closer during the clip, towards `[across, down]`. Check that nothing is cut off at the sides. |
| `caption` | Which caption shows. Clips in a row with the same one share it. |
| `sounds` | Short sounds, each at a moment. |

`poster` is the frame people see before the film plays. The command prints which second to choose in App Store Connect.

Use music the user has the rights to. Without any, the film gets the silent track Apple asks for.

## The captions

`AppStorePack/previews/index.html`, with its texts in `copy/<locale>.json`, as for the screenshots. Every
`data-caption` element covers the whole frame, and what you don't paint stays see-through.

```html
<style>
  :root { font-size: calc(100vw / 88.6); } /* 1rem is 10 px of an 886 px wide film */
  p { position: absolute; left: 0; top: 146rem; animation: in .5s ease-out both,
      out .2s ease-in calc(var(--length) - .2s) forwards; }  /* --length: how long this caption shows */
  @keyframes in { from { transform: translateX(-110%); } }
  @keyframes out { to { transform: translateX(-110%); } }
</style>
<div data-caption="week"><p data-copy="week"></p></div>
```

CSS animations start when the caption does and run at the film's pace. Other ways to animate, such as scripts and
transitions, don't.

- Make captions from what the app is made of: its colours, its shapes, the way its things move. Crumb's are paper that
  comes out of a printer, and the strips of its own chart.
- One line, six words or fewer, in letters of at least 60 px. It should add to the screen, not describe it.
- Put each one where the interface is quiet at that moment, never over what it talks about.

## Cutting and looking

```sh
scripts/asp preview                  # every edit, in every language
scripts/asp preview --locale en-US   # while cutting
```

Films land in `AppStorePack/out/<locale>/previews/`, each with `poster-<name>.png` and `<name>-overview.png`: one picture
a second. A line that starts with FIX is text that is cut off, overlaps, is too small, or leaves before it can be read.

You can't watch the film, so look at the overview in every language, and at the poster. Look for: a caption over the
thing it talks about, a screen from the take before flashing up at a cut, numbers that don't agree between two takes,
anything cut off by a zoom, two pictures in a row with nothing new. Then give the user the film to watch.
