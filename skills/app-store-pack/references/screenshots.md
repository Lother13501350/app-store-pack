# Designing the screenshots

You design a page for this one app; `scripts/asp render` turns it into files. There is no template, on purpose: a
phone on a gradient with a caption above it is what every other listing looks like.

`examples/Crumb/AppStorePack/screenshots/` in this skill's repository is a finished set.

## Before drawing

1. Look at every screen in `takes/` at full size. Read the app's own colours, typefaces and shapes from its code.
2. Find the one thing that is only true of this app: an object it resembles, a gesture, a number, a way it draws data.
   Crumb prints expenses on a receipt, so its set is a receipt. Write the idea down in one sentence. If the sentence
   would fit a competitor, look again.
3. Write the story as five or so claims, one per screenshot, the strongest first. In search results people see the
   first three and nothing else. Each claim is something the app does, in words its user would say.
4. Show the user the idea and the lines before building the page.

## Making it

- Use the app's own colours and shapes. Two or three colours carry a set.
- Give every screenshot its own composition, from what it has to say: a part of the interface at the size of the
  frame, a detail pulled out, a whole phone once. Let things run off the edge.
- Headlines: two short lines, very large. Anything else is one line, or nothing.
- The interface is always the app's real screen, never a drawing of one. Enlarging, cropping and tilting are fine.
  Cut exactly along an element's edge; measure the pixels instead of guessing.
- Parts of a screen go up to about 1.2 times their size before they look soft.
- No badges, awards, prices, ratings, or other companies' logos. No invented numbers.

## The page

`AppStorePack/screenshots/index.html`, with one JSON file of texts per language in `copy/`, such as `copy/en-US.json`.

```html
<style>
  :root { font-size: calc(100vw / 120.6); } /* 1rem is 10 px of a 1206 px wide screenshot, at every size */
</style>
<section data-shot="receipt">                       <!-- one screenshot, 100vw × 100vh; names the file -->
  <h1 data-copy="receipt"></h1>                     <!-- text from copy/<locale>.json; \n breaks the line -->
  <img data-take="print-lunch/receipt"              <!-- takes/print-lunch/<locale>/shots/receipt.png -->
       data-crop="78 232 1050 2022">                <!-- x y width height, in that picture's pixels -->
</section>
```

Sections stand side by side in a row, so an element can run from one screenshot into the next. Size everything in
`rem`, so one page serves every iPhone size. An iPad has another shape: give it `@media (min-aspect-ratio: 2/3)`.

Adjust type per language with `:lang(en)`. The fonts are those on this Mac; put others beside the page and load them
with `@font-face`.

## Rendering and looking

```sh
scripts/asp render                                   # every language, iphone-6.3 and iphone-6.9
scripts/asp render --locale en-US --size iphone-6.3  # while designing
scripts/asp render --landscape                       # for an app that is used sideways
```

Files land in `AppStorePack/out/<locale>/screenshots/<size>/`, with `<size>-overview.png` beside them: the set in a
row, as in the store. A line that starts with FIX is text that is cut off, overlaps, or is too small.

Look at the overview first, then at every file at full size, in every language. Look for: text touching something,
an element cut off by accident, a crop that shows a sliver of its neighbour, a frame that is empty or says what the one
before said. Fix and render again until there is nothing to fix. Then show the user the overview.
