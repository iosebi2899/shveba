#include <metal_stdlib>
using namespace metal;

// Lengths are in screen heights: x runs 0...aspect, y runs 0...1 downwards.

struct Uniforms {
    float2 pixels;
    float2 wallpaperScale;
    float  aspect;
    float  front;       // radius of the wave that brings the scene in
    float  hole;        // radius of the opening that lets the desktop back in
    float  time;
    float  still;       // 1 with Reduce Motion: a plain fade in place of the waves
    float  opacity;
    float  decay;
    float  rain;        // 1 with rain on: misted glass and drops
    float  yuv;         // 1 when the picture is a video frame split into brightness and color
    uint   cellCount;
    float4 ripples[3];  // center, age in seconds
};

struct Drop {
    float2 center;
    float2 radius;
    float  taper;
    float  pad;
};

struct Cell {
    float2 origin;
    float2 size;
    uint   from;
    uint   to;
    float  progress;
    float  pad;
};

constant float  iso   = 0.25;
constant float3 light = float3(-0.42, -0.68, 0.60);

// MARK: Drops, drawn into a height field that lets neighbours flow together

struct DropVertex {
    float4 position [[position]];
    float2 local;
    float  taper;
};

vertex DropVertex dropVertex(uint v [[vertex_id]], uint i [[instance_id]],
                             constant Drop *drops [[buffer(0)]], constant Uniforms &u [[buffer(1)]]) {
    float2 corner = float2(v & 1, v >> 1) * 2 - 1;
    // The field crosses `iso` at 1/sqrt(2) of the quad, so the quad is that much larger than the drop.
    float2 p = drops[i].center + corner * drops[i].radius * 1.41421;
    DropVertex out;
    out.position = float4(p.x / u.aspect * 2 - 1, 1 - p.y * 2, 0, 1);
    out.local = corner;
    out.taper = drops[i].taper;
    return out;
}

static float dropField(float2 q, float taper) {
    q.x *= 1 + taper * smoothstep(0.35, -1.0, q.y);
    float f = saturate(1 - dot(q, q));
    return f * f;
}

fragment float4 dropFragment(DropVertex in [[stage_in]]) {
    return float4(dropField(in.local, in.taper));
}

// MARK: Trails, where a running drop has wiped the mist off the glass

struct ScreenVertex {
    float4 position [[position]];
    float2 uv;
};

vertex ScreenVertex screenVertex(uint v [[vertex_id]]) {
    float2 uv = float2((v << 1) & 2, v & 2);
    return { float4(uv.x * 2 - 1, 1 - uv.y * 2, 0, 1), uv };
}

fragment float4 fadeFragment(constant Uniforms &u [[buffer(0)]]) { return float4(0, 0, 0, u.decay); }

// MARK: The scene

struct Scene {
    constant Uniforms &u;
    texture2d<float> sharp;
    texture2d<float> mist;
    texture2d<float> field;
    texture2d<float> trails;
    texture2d<float> chroma;
    sampler s;

    // The sharp picture. Video arrives as 10-bit BT.709 in video range, in the top bits of 16.
    float3 picture(float2 uv, float lod = 0) const {
        float3 c = sharp.sample(s, uv, level(lod)).rgb;
        if (u.yuv < 0.5) return c;
        constexpr float unit = 65535.0 / 65472.0;
        float y = (c.r * unit * 1023 - 64) / 876;
        float2 uvc = (chroma.sample(s, uv, level(0)).rg * unit * 1023 - 512) / 896;
        return saturate(float3(y + 1.5748 * uvc.y, y - 0.1873 * uvc.x - 0.4681 * uvc.y, y + 1.8556 * uvc.x));
    }

    float2 screen(float2 p) const { return float2(p.x / u.aspect, p.y); }
    float2 wall(float2 p) const { return (screen(p) - 0.5) * u.wallpaperScale + 0.5; }
    float height(float2 p) const { return field.sample(s, screen(p), level(0)).r; }

    float3 background(float2 p) const {
        if (u.rain < 0.5) return picture(wall(p));
        float clear = smoothstep(0.02, 0.5, trails.sample(s, screen(p), level(0)).r);
        float3 fogged = mist.sample(s, wall(p), level(0)).rgb;
        float luma = dot(fogged, float3(0.2126, 0.7152, 0.0722));
        fogged = max(mix(float3(luma), fogged, 1.28), 0.0) * 0.95 + 0.025;
        return mix(fogged, picture(wall(p)), clear * 0.8);
    }

    // A drop is a tiny fisheye: it shows the sharp world behind the misted glass, upside down.
    float3 color(float2 p) const {
        if (u.rain < 0.5) return picture(wall(p));
        float2 texel = 1.0 / float2(field.get_height());
        float f = height(p);
        float3 base = background(p);

        float shadow = smoothstep(iso * 0.4, iso * 2.2, height(p + light.xy * 0.006));
        base *= 1 - 0.28 * shadow;

        float edge = 1.5 / u.pixels.y;
        float2 grad = float2(height(p + float2(texel.x, 0)) - height(p - float2(texel.x, 0)),
                             height(p + float2(0, texel.y)) - height(p - float2(0, texel.y))) / (2 * texel.x);
        float slope = length(grad);
        float inside = smoothstep(-1.0, 1.0, (f - iso) / max(slope * edge, 1e-4));
        if (inside <= 0) return base;

        float2 dir = slope > 1e-4 ? -grad / slope : float2(0);
        float rim = saturate(sqrt(saturate((1 - sqrt(saturate(f))) / (1 - sqrt(iso)))));
        float3 n = float3(dir * rim, sqrt(max(0.0, 1 - rim * rim)));

        float bend = 0.20 * rim * (0.55 + 0.45 * rim);
        float3 c;
        c.r = picture(wall(p - dir * bend * 0.97), 1.5).r;
        c.g = picture(wall(p - dir * bend), 1.5).g;
        c.b = picture(wall(p - dir * bend * 1.03), 1.5).b;

        float3 l = normalize(light);
        float facing = dot(n.xy, normalize(light.xy));
        c *= 1.06 - 0.5 * smoothstep(0.6, 1.0, rim) * (0.6 + 0.4 * facing);
        c += 0.30 * smoothstep(0.35, 0.95, rim) * (1 - smoothstep(0.93, 1.0, rim)) * saturate(-facing);
        c += 0.9 * smoothstep(0.955, 0.985, dot(n, l));
        c += 0.10 * pow(saturate(1 - n.z), 3.0);
        return mix(base, c, inside);
    }
};

// MARK: Liquid numerals

static float smoothUnion(float a, float b, float k) {
    float h = max(k - abs(a - b), 0.0) / k;
    return min(a, b) - h * h * k * 0.25;
}

struct Numerals {
    constant Cell *cells;
    uint count;
    float time;
    texture2d_array<float> glyphs;
    sampler s;

    // How far any digit is into its change, 0 at rest and 1 halfway.
    float melting() const {
        float m = 0;
        for (uint i = 0; i < count; i++) if (cells[i].from != cells[i].to) m = max(m, sin(cells[i].progress * M_PI_F));
        return m;
    }

    // Signed distance to the clock face, negative inside. Between two digits it blends their
    // distance fields and swells a little, which reads as one liquid shape flowing into the next.
    float distance(float2 p) const {
        float d = 1;
        for (uint i = 0; i < count; i++) {
            Cell c = cells[i];
            float2 uv = (p - c.origin) / c.size;
            if (any(uv < 0) || any(uv > 1)) continue;
            float e = c.progress;
            float melt = c.from == c.to ? 0 : sin(e * M_PI_F);
            // Coarser levels of a distance field have rounder corners, as surface tension would.
            float a = glyphs.sample(s, uv, c.from, level(melt * 3.2)).r;
            float b = c.from == c.to ? a : glyphs.sample(s, uv, c.to, level(melt * 3.2)).r;
            float v = mix(a, b, e) - 0.020 * melt;
            v += melt * 0.010 * sin(uv.x * 17 + time * 5) * sin(uv.y * 21 - time * 4);
            d = smoothUnion(d, v * c.size.y, 0.010);
        }
        return d;
    }
};

fragment float4 sceneFragment(ScreenVertex in [[stage_in]],
                              constant Uniforms &u [[buffer(0)]],
                              constant Cell *cells [[buffer(1)]],
                              texture2d<float> sharp [[texture(0)]],
                              texture2d<float> mist [[texture(1)]],
                              texture2d<float> field [[texture(2)]],
                              texture2d<float> trails [[texture(3)]],
                              texture2d_array<float> glyphs [[texture(4)]],
                              texture2d<float> chroma [[texture(5)]]) {
    constexpr sampler s(filter::linear, mip_filter::linear, address::mirrored_repeat);
    constexpr sampler clamped(filter::linear, mip_filter::linear, address::clamp_to_edge);
    Scene scene { u, sharp, mist, field, trails, chroma, s };
    Numerals numerals { cells, u.cellCount, u.time, glyphs, clamped };

    float2 p = float2(in.uv.x * u.aspect, in.uv.y);
    float2 fromCenter = p - float2(u.aspect * 0.5, 0.5);
    float r = length(fromCenter);
    float2 out = r > 1e-4 ? fromCenter / r : float2(0);
    float angle = atan2(fromCenter.y, fromCenter.x);
    float wobble = (sin(angle * 3 + u.time * 1.3) + 0.6 * sin(angle * 5 - u.time * 1.9)) * 0.010;

    // Two water fronts: one spreads the scene over the desktop, the other opens it again.
    float alpha = u.opacity, lip = 0, glow = 0;
    float2 shift = 0;
    if (u.still < 0.5) {
        float px = 1.5 / u.pixels.y;
        float a = u.front * (1 + wobble) - r;
        float b = r - u.hole * (1 + wobble);
        alpha *= smoothstep(-px, px, a);
        if (u.hole > 0) alpha *= smoothstep(-px, px, b);
        if (alpha <= 0) return float4(0);

        float width = 0.055;
        if (a < 1.2) {
            float t = saturate(1 - a / width);
            shift -= out * t * t * 0.16;
            shift += out * 0.016 * sin(a * 42) * exp(-a * 5.5);
            lip = max(lip, t);
            glow += 0.05 * cos(a * 42) * exp(-a * 5.5) * dot(out, normalize(light.xy));
        }
        if (u.hole > 0 && b < 1.2) {
            float t = saturate(1 - b / width);
            shift += out * t * t * 0.16;
            shift += out * 0.012 * sin(b * 42) * exp(-b * 6);
            lip = max(lip, t);
        }
    }

    // Rings from drops landing on the water, bending the light as they pass.
    for (uint i = 0; i < 3; i++) {
        float age = u.ripples[i].z;
        if (age > 6) continue;
        float2 v = p - u.ripples[i].xy;
        float dist = length(v), behind = dist - age * 0.19;
        float2 dir = dist > 1e-4 ? v / dist : float2(0);
        float width = 0.030 + age * 0.012;
        float ring = exp(-behind * behind / (width * width)) * smoothstep(0.0, 0.25, age) * exp(-age * 0.62) * smoothstep(6.0, 4.5, age);
        float phase = behind * 88;
        shift += dir * 0.011 * ring * sin(phase);
        glow += 0.085 * ring * cos(phase) * dot(dir, normalize(light.xy));
    }

    float2 q = p + shift;
    float d = numerals.distance(q);
    float3 c;
    float edge = 1.0 / u.pixels.y;

    if (d < edge * 1.5) {
        // A wider step while melting rounds off the creases where two digits meet.
        float e = mix(0.0016, 0.0060, numerals.melting());
        float2 g = float2(numerals.distance(q + float2(e, 0)) - numerals.distance(q - float2(e, 0)),
                          numerals.distance(q + float2(0, e)) - numerals.distance(q - float2(0, e)));
        float2 dir = length(g) > 1e-6 ? normalize(g) : float2(0);
        float t = saturate(-d / 0.0125);
        float rim = 1 - sqrt(saturate(1 - (1 - t) * (1 - t)));
        // Thick glass: the rim bends in light from well outside the stroke, the middle stays calm.
        float3 glass = scene.color(q + dir * rim * 0.075);
        // The body frosts what is behind it, so a busy picture never breaks up the digits.
        glass = mix(glass, mist.sample(s, scene.wall(q + dir * rim * 0.05), level(0)).rgb, 0.80 - 0.45 * rim);
        glass = glass * 1.22 + 0.05;
        // Dark pictures get a brighter clock, so it reads as clearly as on the lock screen.
        float luma = dot(glass, float3(0.2126, 0.7152, 0.0722));
        glass = mix(glass, float3(1), mix(0.68, 0.46, smoothstep(0.1, 0.6, luma)) - 0.14 * rim);

        // Light catches the edge facing it and, refracted, the edge opposite.
        float facing = dot(dir, normalize(light.xy));
        float line = smoothstep(0.0030, 0.0008, -d);
        glass += line * (0.62 * pow(saturate(facing), 1.5) + 0.40 * pow(saturate(-facing), 2.0));
        glass -= 0.16 * smoothstep(0.0095, 0.0025, -d) * (1 - line) * (0.35 + 0.65 * saturate(-facing));
        float cover = smoothstep(edge, -edge, d);
        c = cover < 1 ? mix(scene.color(q), glass, cover) : glass;
    } else {
        c = scene.color(q);
        float s1 = numerals.distance(q - float2(0, 0.007));
        c *= 1 - 0.20 * exp(-max(s1, 0.0) * 55);
    }

    // Quiet the bands where the date and the controls sit, as the lock screen does.
    c *= 1 - 0.16 * smoothstep(0.30, 0.0, p.y) - 0.26 * smoothstep(0.62, 1.0, p.y);

    c += glow;
    c += lip * lip * 0.10 + 0.55 * smoothstep(0.86, 0.99, lip) * saturate(0.45 - 0.75 * out.y - 0.3 * out.x);
    c += (fract(sin(dot(in.position.xy, float2(12.9898, 78.233))) * 43758.5453) - 0.5) / 255;
    return float4(saturate(c) * alpha, alpha);
}
