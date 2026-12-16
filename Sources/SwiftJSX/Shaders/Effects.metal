// The built-in shader effects behind the `effect` prop (see Effects.swift).
// Precompiled into Resources/shaders/effects-<sdk>.metallib by
// scripts/build-shaders.sh, so building the package doesn't need the Metal
// toolchain. Gadgets can't bring their own shader source: SwiftUI only takes
// precompiled libraries, and a runtime-compiled one crashes it.
//
// Colors are premultiplied; positions are in points from the view's top left.

#include <metal_stdlib>
#include <SwiftUI/SwiftUI_Metal.h>
using namespace metal;

static float hash21(float2 p) {
    p = fract(p * float2(123.34, 456.21));
    p += dot(p, p + 45.32);
    return fract(p.x * p.y);
}

static half3 hue(float h) {
    float3 k = float3(1.0, 2.0 / 3.0, 1.0 / 3.0);
    float3 p = abs(fract(float3(h) + k) * 6.0 - 3.0);
    return half3(clamp(p - 1.0, 0.0, 1.0));
}

// A ripple spreading from `origin` (after a tap): a damped sine that pushes
// pixels outwards and brightens the crests.
[[ stitchable ]] half4 fxRipple(float2 position, SwiftUI::Layer layer, float2 origin, float time,
                                float amplitude, float frequency, float decay, float speed) {
    float distance = length(position - origin);
    float t = max(0.0, time - distance / max(speed, 1.0));
    float amount = amplitude * sin(frequency * t) * exp(-decay * t);
    float2 direction = distance > 0.001 ? (position - origin) / distance : float2(0.0);
    half4 color = layer.sample(position + amount * direction);
    if (amplitude > 0.0) color.rgb += half(0.3 * amount / amplitude) * color.a;
    return color;
}

// A flag-like wave: rows shift up and down along x, moving with time.
[[ stitchable ]] float2 fxWave(float2 position, float time, float amplitude, float wavelength, float speed) {
    float phase = (position.x / max(wavelength, 1.0) + time * speed) * 6.2831853;
    return position + float2(0.0, amplitude * sin(phase));
}

// Film grain: per-pixel noise, new every frame when animated.
[[ stitchable ]] half4 fxNoise(float2 position, half4 color, float time, float amount) {
    float n = hash21(floor(position) + floor(time * 24.0) * 7.31) - 0.5;
    return half4(color.rgb + half(n * amount) * color.a, color.a);
}

// A holographic foil: rainbow bands that slide with the tilt (and time),
// screened over the view, with fine glints.
[[ stitchable ]] half4 fxHolographic(float2 position, half4 color, float2 size, float2 tilt, float time, float intensity) {
    float2 uv = position / max(size, float2(1.0));
    float band = uv.x * 0.9 + uv.y * 0.5 + tilt.x * 0.8 - tilt.y * 0.5 + time * 0.05;
    half3 rainbow = hue(fract(band * 1.3)) * 0.75 + 0.25;
    float glint = pow(max(0.0, sin((uv.x * 0.7 - uv.y + tilt.x * 0.5 + tilt.y * 0.3) * 14.0)), 60.0);
    float sparkle = step(0.998, hash21(floor(position / 2.0))) * (0.5 + 0.5 * sin(time * 6.0 + uv.x * 40.0 + tilt.x * 20.0));
    half3 screened = 1.0 - (1.0 - color.rgb) * (1.0 - rainbow * color.a);
    half3 rgb = mix(color.rgb, screened, half(intensity)) + half((glint * 0.2 + sparkle * 0.5) * intensity) * color.a;
    return half4(min(rgb, color.a), color.a);
}

// Blocky pixels `size` points wide: each block the average of 4×4 samples,
// so thin lines (text) show as softer blocks instead of vanishing.
[[ stitchable ]] half4 fxPixelate(float2 position, SwiftUI::Layer layer, float size) {
    float s = max(size, 1.0);
    float2 corner = floor(position / s) * s;
    half4 sum = half4(0.0);
    for (int y = 0; y < 4; y++) {
        for (int x = 0; x < 4; x++) {
            sum += layer.sample(corner + (float2(x, y) + 0.5) * (s / 4.0));
        }
    }
    return sum / 16.0;
}

// Red and blue pulled apart (a glitchy lens).
[[ stitchable ]] half4 fxChromatic(float2 position, SwiftUI::Layer layer, float2 offset) {
    half4 r = layer.sample(position + offset);
    half4 g = layer.sample(position);
    half4 b = layer.sample(position - offset);
    return half4(r.r, g.g, b.b, max(max(r.a, g.a), b.a));
}

// A diagonal band of light sweeping across (`progress` 0…1).
[[ stitchable ]] half4 fxShine(float2 position, half4 color, float2 size, float progress, float width, float intensity) {
    float x = (position.x + position.y * 0.5) / max(size.x + size.y * 0.5, 1.0);
    float sweep = progress * (1.0 + 2.0 * width) - width;
    float band = smoothstep(width, 0.0, abs(x - sweep)) * intensity;
    return half4(min(color.rgb + half(band) * color.a, color.a), color.a);
}

// MARK: Game looks

// Hard-edged pixels: each `scale`-point cell (from `origin`) shows the color at
// its center, so a canvas drawn at a low `resolution` looks like real pixels.
[[ stitchable ]] half4 fxPixelGrid(float2 position, SwiftUI::Layer layer, float scale, float2 origin) {
    float2 p = position - origin;
    float2 cell = (floor(p / scale) + 0.5) * scale + origin;
    return layer.sample(cell);
}

// An old TV: the picture bulges (`curvature`), with dark lines every
// `spacing` points, red and blue a little apart, a darker rim and a faint flicker.
[[ stitchable ]] half4 fxCRT(float2 position, SwiftUI::Layer layer, float2 size, float curvature, float scanlines,
                             float spacing, float vignette, float aberration, float time) {
    float2 uv = position / max(size, float2(1.0));
    float2 c = uv * 2.0 - 1.0;
    float2 bent = c * (1.0 + curvature * 0.12 * dot(c, c));
    float2 inside = step(abs(bent), float2(1.0));
    if (inside.x * inside.y < 0.5) return half4(0.0, 0.0, 0.0, 1.0);
    float2 p = (bent + 1.0) * 0.5 * size;
    half4 g = layer.sample(p);
    half r = layer.sample(p + float2(aberration, 0.0)).r;
    half b = layer.sample(p - float2(aberration, 0.0)).b;
    half4 color = half4(r, g.g, b, g.a);
    float line = 0.5 + 0.5 * cos(p.y * 6.2831853 / max(spacing, 1.0));
    float shade = 1.0 - scanlines * (1.0 - line);
    float rim = smoothstep(1.45, 0.55, length(bent));
    float flicker = 1.0 - 0.015 * sin(time * 50.0);
    color.rgb *= half(shade * mix(1.0, rim, vignette) * flicker * (1.0 + scanlines * 0.25));
    return color;
}

static float bayer4(float2 p) {
    int x = int(fmod(p.x, 4.0)), y = int(fmod(p.y, 4.0));
    const float m[16] = { 0, 8, 2, 10, 12, 4, 14, 6, 3, 11, 1, 9, 15, 7, 13, 5 };
    return (m[y * 4 + x] + 0.5) / 16.0;
}

// Ordered dithering in `size`-point dots: fewer shades per channel (`levels`),
// or, with `count` colors, every pixel one of those colors picked by brightness
// (four greens for an old handheld, two inks for a printed look).
[[ stitchable ]] half4 fxDither(float2 position, half4 color, float size, float levels, float count,
                                half4 c0, half4 c1, half4 c2, half4 c3) {
    if (color.a <= 0.0) return color;
    float threshold = bayer4(floor(position / max(size, 1.0))) - 0.5;
    half3 rgb = color.rgb / color.a;
    if (count >= 2.0) {
        float luma = dot(float3(rgb), float3(0.299, 0.587, 0.114));
        float x = clamp(luma * (count - 1.0) + threshold, 0.0, count - 1.0);
        int i = int(round(x));
        half4 picked = i == 0 ? c0 : i == 1 ? c1 : i == 2 ? c2 : c3;
        return half4(picked.rgb * color.a, color.a);
    }
    float n = max(levels - 1.0, 1.0);
    float3 q = floor(float3(rgb) * n + threshold + 0.5) / n;
    return half4(half3(clamp(q, 0.0, 1.0)) * color.a, color.a);
}

// A soft glow around bright things (neon): bright samples in two rings around
// each pixel, added on top.
[[ stitchable ]] half4 fxBloom(float2 position, SwiftUI::Layer layer, float radius, float intensity, float threshold) {
    half4 base = layer.sample(position);
    float3 glow = float3(0.0);
    float total = 0.0;
    // 32 samples on a golden-angle spiral (a Vogel disk), turned a random amount per
    // pixel and weighted like a gaussian: a smooth halo at any radius, never copies.
    float spin = hash21(floor(position)) * 6.2831853;
    for (int i = 0; i < 32; i++) {
        float t = (float(i) + 0.5) / 32.0;
        float r = sqrt(t) * radius;
        float a = float(i) * 2.3999632 + spin;
        float weight = exp(-3.0 * t);
        half4 s = layer.sample(position + float2(cos(a), sin(a)) * r);
        float luma = dot(float3(s.rgb), float3(0.299, 0.587, 0.114));
        glow += float3(s.rgb) * smoothstep(threshold, threshold + 0.25, luma) * weight;
        total += weight;
    }
    glow = glow / total * intensity * 2.2;
    return half4(min(base.rgb + half3(glow), half3(1.0)), max(base.a, half(min(1.0, dot(glow, float3(0.33))))));
}

// Paper: grain and fibers under the drawing, with a warm tint.
[[ stitchable ]] half4 fxPaper(float2 position, half4 color, float amount, half4 tint) {
    float grain = hash21(floor(position)) * 0.6 + hash21(floor(position / 3.0) + 17.0) * 0.4;
    float fiber = 0.5 + 0.5 * sin(position.x * 0.35 + sin(position.y * 0.05) * 6.0 + hash21(floor(position / 40.0)) * 6.0);
    float shade = 1.0 - amount * (0.10 * grain + 0.05 * fiber);
    half3 tinted = mix(color.rgb, color.rgb * tint.rgb, half(amount));
    return half4(tinted * half(shade), color.a);
}

// Hand-drawn wobble: edges waver like pencil lines, re-drawn `fps` times a second ("boiling").
[[ stitchable ]] float2 fxSketch(float2 position, float time, float amount, float fps, float scale) {
    float frame = floor(time * max(fps, 0.0));
    float2 cell = floor(position / max(scale, 1.0));
    float2 jitter = float2(hash21(cell + frame * 3.1), hash21(cell + 41.0 + frame * 1.7)) - 0.5;
    float2 slow = float2(sin(position.y * 0.07 + frame), cos(position.x * 0.07 + frame * 1.3));
    return position + (jitter * 0.6 + slow * 0.4) * amount;
}

// Fewer flat shades (a poster, or toon shading on a 3D-looking scene).
[[ stitchable ]] half4 fxPosterize(float2 position, half4 color, float levels) {
    if (color.a <= 0.0) return color;
    float n = max(levels - 1.0, 1.0);
    half3 rgb = color.rgb / color.a;
    half3 q = half3(floor(float3(rgb) * n + 0.5) / n);
    return half4(q * color.a, color.a);
}

// Ink outlines where brightness changes sharply (a comic or toon look).
[[ stitchable ]] half4 fxInk(float2 position, SwiftUI::Layer layer, float thickness, float strength, half4 ink) {
    half4 c = layer.sample(position);
    float2 d = float2(thickness, 0.0);
    float l = dot(float3(layer.sample(position - d.xy).rgb), float3(0.333));
    float r = dot(float3(layer.sample(position + d.xy).rgb), float3(0.333));
    float u = dot(float3(layer.sample(position - d.yx).rgb), float3(0.333));
    float b = dot(float3(layer.sample(position + d.yx).rgb), float3(0.333));
    float la = layer.sample(position - d.xy).a, ra = layer.sample(position + d.xy).a;
    float ua = layer.sample(position - d.yx).a, ba = layer.sample(position + d.yx).a;
    float edge = length(float2(r - l, b - u)) + length(float2(ra - la, ba - ua));
    float e = smoothstep(0.08, 0.3, edge) * strength;
    half alpha = max(c.a, half(e));
    return half4(mix(c.rgb, ink.rgb * alpha, half(e)), alpha);
}
