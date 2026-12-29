/// The glass of `Glass`, worked out by the GPU for a whole bar at once. All drops are one field of distances, so
/// neighbours run into each other, form necks and tear. With `pull`, `energy` and `slosh` at zero every point has
/// the colour of the still pictures; that is what lets them take over unseen. Compiled when a glass theme is chosen.
enum LiquidShader {
    static let source = """
    #include <metal_stdlib>
    using namespace metal;

    struct Drop {
        float4 box;     // left, right, middle, half height
        float4 state;   // pull at the left, opacity, number of colours, energy
        float4 level;   // where the liquid ends, 1 if there is any, 1 if its surface shows, slosh
        float4 light;   // sway, press, finger, 1 for a drop that lies on others
        float4 lens;    // left, right, half height, amount
        float4 more;    // pull at the right
        float4 inks[6];
    };
    struct Scene { float4 size; };   // width, height, clear, number of drops

    struct Out { float4 position [[position]]; };
    vertex Out cover(uint i [[vertex_id]]) {
        float2 p = float2((i << 1) & 2, i & 2);
        return { float4(p * 2 - 1, 0, 1) };
    }

    static float bend(float depth) { return clamp(1 - depth / 8, 0.0, 1.0); }
    static float wave(float y) { return 1.1 * sin(y / 30 * M_PI_F * 1.6); }

    struct Hit { float depth; float2 out; float3 ink; float t, wet, line, opacity, left, right, energy, sway, glow; };

    /// `out` points away from the drop.
    static float2 capsule(float2 p, float4 box, thread float2 &out) {
        float h = min(box.w, max(0.01, (box.y - box.x) / 2));
        float2 way = float2(p.x < box.x + h ? p.x - box.x - h : max(0.0, p.x - box.y + h), p.y - box.z);
        float l = length(way);
        out = l < 0.01 ? float2(0) : way / l;
        return float2(h - 0.5 - l, h);
    }

    static Hit touch(float2 p, constant Drop &d) {
        Hit s;
        s.depth = capsule(p, d.box, s.out).x;
        // The ends of the still pictures keep their width, only the middle stretches.
        float x = p.x - d.box.x, w = d.box.y - d.box.x;
        float m = x < 15 ? x : x > w - 15 ? x - w + 94 : 15 + (x - 15) / max(1.0, w - 30) * 64;
        s.t = clamp((m - 4) / 86, 0.0, 1.0);
        float place = s.t * (d.state.z - 1);
        int i = int(place), last = int(d.state.z) - 1;
        s.ink = mix(d.inks[i].rgb, d.inks[min(last, i + 1)].rgb, place - i);
        float away = p.x - d.level.x - wave(p.y) - d.level.w * (p.y - 15) * 0.42;
        s.wet = d.level.y * (1 - smoothstep(-0.5, 0.5, away));
        s.line = d.level.y * d.level.z * exp(-pow(away / 0.7, 2)) * 0.6;
        s.opacity = d.state.y;
        s.left = d.state.x;
        s.right = d.more.x;
        s.energy = d.state.w;
        s.sway = d.light.x;
        float2 f = p - float2(d.light.z, 15);
        s.glow = d.light.y * exp(-dot(f, f) / 900);
        return s;
    }

    /// `b` begins further to the right.
    static Hit join(Hit a, Hit b) {
        float k = max(a.right, b.left), h = k < 0.01 ? step(a.depth, b.depth) : clamp(0.5 + 0.5 * (b.depth - a.depth) / k, 0.0, 1.0);
        Hit s;
        s.depth = mix(a.depth, b.depth, h) + k * h * (1 - h);
        s.out = mix(a.out, b.out, h);
        s.ink = mix(a.ink, b.ink, h);
        s.t = mix(a.t, b.t, h);
        s.wet = mix(a.wet, b.wet, h);
        s.line = mix(a.line, b.line, h);
        s.opacity = mix(a.opacity, b.opacity, h);
        s.left = mix(a.left, b.left, h);
        s.right = mix(a.right, b.right, h);
        s.energy = mix(a.energy, b.energy, h);
        s.sway = mix(a.sway, b.sway, h);
        s.glow = max(a.glow, b.glow);
        return s;
    }

    static float3 ground(float3 ink, float depth, float t, float y, bool clear) {
        float u = bend(depth), drift = 0.62 + 0.38 * cos(M_PI_F * (t * 1.4 - y / 30));
        return clear ? ink * drift * (0.05 + 1.05 * pow(u, 1.7)) + 0.03 : ink * (0.44 * drift + 0.30 * u * u) + 0.05;
    }
    static float3 liquid(float3 ink, float depth, float y) {
        return ink * (0.62 + 0.30 * (1 - y / 30) + 0.35 * pow(bend(depth), 2)) * 0.8;
    }
    static float edge(float d) { return 1 - smoothstep(0.35, 1.5, d); }
    /// The light comes from the upper left; it wanders round the edge while the drop moves.
    static float3 rim(float depth, float2 out, float sway) {
        float a = sway * 0.9, c = cos(a), s = sin(a);
        float2 sun = float2(-0.447 * c + 0.894 * s, 0.894 * c + 0.447 * s);
        float facing = dot(out, sun), lift = 0.16 + 0.95 * pow(abs(facing), 3) * (facing > 0 ? 1 : 0.62);
        return float3(edge(depth + 0.16), edge(depth), edge(depth - 0.16)) * lift * 0.8 + 0.10 * pow(bend(depth), 3) * max(0.0, facing);
    }

    static float4 over(float4 top, float4 below) { return top + below * (1 - top.a); }

    static float4 shade(Hit s, float2 p, constant Drop *drops, int count, bool clear) {
        float cover = smoothstep(-0.35, 0.35, s.depth) * s.opacity;
        if (cover <= 0) return float4(0);
        float u = bend(s.depth);
        float3 color = mix(ground(s.ink, s.depth, s.t, p.y, clear), liquid(s.ink, s.depth, p.y), s.wet) + s.line * (1 - u) * smoothstep(0.8, 1.8, s.depth);
        if (s.energy > 0.001 && u > 0.01) {
            // Where the glass bends it shows what lies beside it, a little further out for red than for blue.
            float3 seen = float3(0);
            for (int k = 0; k < 3; k++) {
                float x = p.x + s.out.x * u * (26 - 5 * k), sum = 0.02, part = 0;
                for (int i = 0; i < count; i++) {
                    float4 b = drops[i].box;
                    float away = max(0.0, max(b.x - x, x - b.y)), w = exp(-away / 5) * drops[i].state.y;
                    part += drops[i].inks[0][k] * w;
                    sum += w;
                }
                seen[k] = part / sum;
            }
            color += seen * u * u * 0.55 * s.energy * abs(s.out.x);
        }
        color += (s.ink * 0.24 + 0.09) * s.glow;
        return float4(clamp(color + rim(s.depth, s.out, s.sway) * (1 + 0.5 * s.energy), 0.0, 1.0) * cover, cover);
    }

    /// The lens of a slider. It bends the end of the liquid below it.
    static float4 lens(float2 p, constant Drop &d, bool clear) {
        float2 out;
        float2 c = capsule(p, float4(d.lens.x, d.lens.y, 15, d.lens.z), out);
        float cover = smoothstep(-0.35, 0.35, c.x) * d.state.y * smoothstep(0.0, 0.25, d.lens.w);
        if (cover <= 0) return float4(0);
        float u = bend(c.x), y = p.y;
        float away = (p.x - d.level.x) * (1 - 0.35 * u * u) - 1.5 * wave(y) - d.level.w * (y - 15) * 0.6;
        float wet = 1 - smoothstep(-0.6, 0.6, away);
        float3 ink = d.inks[0].rgb;
        float3 color = liquid(ink, c.x, y) * 1.12 * wet + (ground(ink, c.x, 0.5, y, clear) + 0.05) * (1 - wet);
        color += 0.05 + 0.12 * exp(-pow(away / 0.8, 2)) * (1 - u) + (ink * 0.35 + 0.12) * d.light.y * u;
        return float4(clamp(color + rim(c.x, out, d.light.x) * 1.15, 0.0, 1.0) * cover, cover);
    }

    fragment float4 pour(Out in [[stage_in]], constant Scene &scene [[buffer(0)]], constant Drop *drops [[buffer(1)]]) {
        float2 p = float2(in.position.x / 2, scene.size.y - in.position.y / 2);
        int count = int(scene.size.w);
        bool clear = scene.size.z > 0, any = false;
        Hit all;
        for (int i = 0; i < count; i++) {
            if (drops[i].light.w > 0) continue;
            Hit one = touch(p, drops[i]);
            all = any ? join(all, one) : one;
            any = true;
        }
        float4 color = any ? shade(all, p, drops, count, clear) : float4(0);
        for (int i = 0; i < count; i++) {
            if (drops[i].light.w > 0) color = over(shade(touch(p, drops[i]), p, drops, count, clear), color);
            if (drops[i].lens.w > 0.01) color = over(lens(p, drops[i], clear), color);
        }
        return color;
    }
    """
}
