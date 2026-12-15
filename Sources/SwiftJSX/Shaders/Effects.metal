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
