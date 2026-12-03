// Shared by the fragment shaders: the push constants, and turning the video's non-linear R'G'B'
// into the output's.

// Keep in sync with PushConstants in vulkan_renderer.cpp
layout(push_constant) uniform PushConstants {
    vec4 uvRect;
    vec4 uvClamp;
    vec4 params;   // x = dither amplitude, y = frame counter, z = output mode, w = content peak nits
    vec4 params2;  // x = SDR reference white nits, y = quarter turns clockwise to pre-rotate by
    vec4 params3;  // x = sharpening strength 0 to 1, y = one source texel in U, z = one source texel in V
    vec4 params4;  // x = contrast, y = saturation, z = gamma, all 1.0 is neutral; w unused
    vec4 ycbcr;    // Planar video: x = Kr, y = Kb, z = chroma midpoint, w = chroma U offset
} pc;

const float OUTPUT_PASSTHROUGH = 0.0;
const float OUTPUT_PQ_TO_SDR = 1.0;

// Interleaved gradient noise (Jimenez 2014). Its energy sits at high spatial frequencies
// like blue noise, so the dither reads as fine grain rather than blotches.
float ign(vec2 p) {
    return fract(52.9829189 * fract(dot(p, vec2(0.06711056, 0.00583715))));
}

// SMPTE ST 2084 EOTF, returning linear light where 1.0 is 10000 nits
vec3 pqToLinear(vec3 e) {
    const float m1 = 0.1593017578125;
    const float m2 = 78.84375;
    const float c1 = 0.8359375;
    const float c2 = 18.8515625;
    const float c3 = 18.6875;
    vec3 ep = pow(max(e, 0.0), vec3(1.0 / m2));
    return pow(max(ep - c1, 0.0) / (c2 - c3 * ep), vec3(1.0 / m1));
}

// HDR10 content on a surface that cannot take it: map to SDR BT.709
vec3 pqToSdr(vec3 e) {
    float sdrWhite = pc.params2.x;
    vec3 lin = pqToLinear(e) * (10000.0 / sdrWhite);

    // BT.2020 to BT.709 primaries (column-major)
    lin = mat3(1.6605, -0.1246, -0.0182,
              -0.5876,  1.1329, -0.1006,
              -0.0728, -0.0083,  1.1187) * lin;
    lin = max(lin, 0.0);

    // Extended Reinhard on luminance, with the content peak mapped to SDR white
    float white = max(pc.params.w / sdrWhite, 1.0);
    float l = dot(lin, vec3(0.2126, 0.7152, 0.0722));
    if (l > 0.0) {
        float lt = l * (1.0 + l / (white * white)) / (1.0 + l);
        lin *= lt / l;
    }

    return pow(clamp(lin, 0.0, 1.0), vec3(1.0 / 2.2));
}

// Robust Contrast Adaptive Sharpening, from AMD FidelityFX Super Resolution 1.0
// (Copyright (c) 2021 Advanced Micro Devices, Inc., MIT licence; see
// app/src/main/assets/licenses/fidelityfx-rcas.txt). The full CAS filter is a
// compute shader, and this renderer draws one fragment per output pixel, so it
// uses RCAS instead: the same lobe idea, with a five tap cross instead of the
// full 3x3 neighbourhood. Meta's compositor sharpening is built on RCAS too.
// b, d, f, h are the neighbours one source texel up, left, right and down, e is
// the centre. The lobe is worked out from luma only, and one weight scales all
// three channels, so hues do not shift. Sharpness 0 to 1, peak neighbour weight
// -1/8 at full strength. Flat areas come out unchanged: when every sample is
// the same colour the weights sum to one. Only call this when sharpness is
// above zero; at zero the caller skips the neighbour samples entirely.
vec3 rcasSharpen(vec3 b, vec3 d, vec3 e, vec3 f, vec3 h, float sharpness) {
    const vec3 lumaWeights = vec3(0.2126, 0.7152, 0.0722);
    float mn = min(min(dot(b, lumaWeights), dot(d, lumaWeights)),
                   min(dot(e, lumaWeights), min(dot(f, lumaWeights), dot(h, lumaWeights))));
    float mx = max(max(dot(b, lumaWeights), dot(d, lumaWeights)),
                   max(dot(e, lumaWeights), max(dot(f, lumaWeights), dot(h, lumaWeights))));
    // How far the neighbourhood is from black and white, softened by a square
    // root so the amount does not flicker frame to frame.
    float lobe = max(min(mn, 2.0 - mx) / max(mx, 1e-4), 0.0);
    lobe = sqrt(lobe);
    float w = lobe * (-0.125 * sharpness);
    return (b * w + d * w + f * w + h * w + e) / (1.0 + 4.0 * w);
}

// Colour grading from the Color sliders, in Settings and the in-stream menu.
// Contrast pivots on middle grey, saturation mixes towards luma, and gamma
// lifts or drops the mid-tones: above 1.0 it opens up crushed shadows without
// moving black or white. Applied after tone mapping, so SDR and tone-mapped
// HDR grade the same. All three at 1.0 leave the picture untouched.
vec3 gradeColor(vec3 color) {
    float contrast = pc.params4.x;
    float saturation = pc.params4.y;
    float gamma = pc.params4.z;
    if (contrast != 1.0) {
        color = (color - 0.5) * contrast + 0.5;
    }
    if (saturation != 1.0) {
        float luma = dot(color, vec3(0.2126, 0.7152, 0.0722));
        color = mix(vec3(luma), color, saturation);
    }
    if (gamma != 1.0) {
        color = pow(max(color, 0.0), vec3(1.0 / gamma));
    }
    return color;
}

vec4 outputColor(vec3 color) {
    if (pc.params.z == OUTPUT_PQ_TO_SDR) {
        color = pqToSdr(color);
    }
    color = gradeColor(color);

    float amplitude = pc.params.x;
    if (amplitude > 0.0) {
        // Triangular dither of +/- 1 LSB from two decorrelated noise samples, moved each
        // frame so the pattern averages out over time instead of sitting still.
        vec2 p = gl_FragCoord.xy + 5.588238 * mod(pc.params.y, 64.0);
        float n = ign(p) + ign(p + vec2(47.0, 17.0)) - 1.0;
        color += n * amplitude;
    }

    return vec4(color, 1.0);
}
