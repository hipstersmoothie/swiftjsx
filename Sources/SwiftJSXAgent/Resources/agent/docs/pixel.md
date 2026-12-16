# Pixel art and 8-bit games

Pixel art is rows of characters. Each character is a palette color, and "." is clear:

```tsx
const hero: PixelArt = {
  palette: "arcade",
  frames: [
    ["..0000..", ".0ffff0.", ".0f1f10.", ".0ffff0.", "..0cc0..", ".0cccc0.", "..0..0..", ".00..00."],
    ["..0000..", ".0ffff0.", ".0f1f10.", ".0ffff0.", "..0cc0..", ".0cccc0.", "..0.00..", "..00...."],
  ],
};
```

- Palettes:
  - "arcade" (16 colors): 0 black, 1 navy, 2 plum, 3 green, 4 brown, 5 gray, 6 silver, 7 white, 8 red, 9 orange, a yellow, b lime, c blue, d lavender, e pink, f peach.
  - "handheld": 4 greens, 0 darkest to 3 lightest.
  - "pastel" and "mono" also exist.
  - Your own: `{ a: "#ab5236", b: "#5f574f" }`.
- Use `pixels: [...]` for a single picture, or `frames: [[...], [...]]` for animation. Keep sprites small: 8×8 or 16×16.
- Draw with care:
  - A dark outline (0) around light shapes.
  - Two or three shades per material, with light from the top-left.
  - Eyes two pixels apart.
  - Two frames for walking, legs alternating.
- Where pixel art goes:
  - **Scene2D**: `<Sprite art={hero} fps={6} />` and `<TileMap2D>` (docs "games"). Best for platformers and physics.
  - **Canvas**: the `sprites`/`tilemaps` props with `ctx.drawSprite` and `ctx.drawTilemap`, plus `resolution={160}` (docs "canvas"). Best for shooters and anything where you own every pixel.
  - **Views**: `<PixelText text="GAME OVER" size={24} color="#ffec27" shadow="#000" />` for titles and HUDs in the pixel font (A–Z, 0–9, punctuation, ♥ ★ × • arrows).
- A tilemap: `{ tileSize: 8, legend: { "#": "brick", "=": "#29adff" }, tiles: ["....", "#==#"] }`. The legend maps a character to a sprite name or a color.
- The finishing touch:
  - `effect={{ type: "crt" }}` (a curved screen with scanlines), "scanlines" or "dither" on a canvas or any view. Scene2D uses `post="crt"`.
  - A chiptune: `useSong` (docs "audio").
  - 8-bit sound effects: "blip", "shoot", "pickup", "hurt", "boom", "zap".
  - `<VirtualPad look="pixel">`.
