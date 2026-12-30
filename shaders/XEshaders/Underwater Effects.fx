// Underwater Effects
// Light rays and distortion wobble
// Hrnchamd
// v2

// Compatibility: MGE XE 0
int mgeflags = 17;


texture lastshader;
texture depthframe;
texture watertexture;

sampler s0 = sampler_state { texture = <lastshader>; magfilter = linear; minfilter = linear; };
sampler s1 = sampler_state { texture = <depthframe>; magfilter = point; minfilter = point; };
sampler s2 = sampler_state { texture = <watertexture>; magfilter = linear; minfilter = linear; };


matrix mview;
matrix mproj;
float3 eyepos;
float3 eyevec;
float3 sunpos;
float3 suncol;
float sunvis;
float time;
float waterlevel;
float2 rcpres;

static float lf = (0.2 + 0.8*sunvis) * (0.32*suncol.r + 0.47*suncol.g + 0.21*suncol.b);
static const float4 lightcolour = float4(0.6, 0.91, 1.0, 0);



float4 sample0(sampler2D s, float2 t)
{
    return tex2Dlod(s, float4(t, 0, 0));
}

float3 toWorld(float2 tex)
{
    float3 v = float3(mview[0][2], mview[1][2], mview[2][2]);
    v += (1/mproj[0][0] * (2*tex.x-1)).xxx * float3(mview[0][0], mview[1][0], mview[2][0]);
    v += (-1/mproj[1][1] * (2*tex.y-1)).xxx * float3(mview[0][1], mview[1][1], mview[2][1]);
    return v;
}

float fetch(float3 tex, float uw)
{
    float c = tex3D(s2, float3(tex.xy / 3308, 0.22 * time)).b;
    return pow(c, 0.25) * saturate(exp(tex.z/90)) * saturate(1 + tex.z/uw);
}

//------------------------------------------------------------
// Suspended dust, after "Underwater dust raymarching" by vtastek.
// Walks a grid of world space cells along the view ray. Each cell may hold
// one particle: a soft mote, a ragged flake, a curled fibre or a small clump.

static const float dustAmount = 0.30;     // share of cells holding a particle, 0 disables
static const float dustSize = 1.0;        // particle size
static const float dustOpacity = 0.75;
static const float dustCell = 55;         // spacing, world units
static const float dustRange = 850;       // how far dust is visible
static const float3 dustDrift = float3(5, 3, 1.5); // current, units per second

float3 hash3(float3 p)
{
    p = frac(p * float3(0.1031, 0.1030, 0.0973));
    p += dot(p, p.yxz + 33.33);
    return frac((p.xxy + p.yxx) * p.zyx);
}

// Opacity of one particle. q is the offset across the view ray, px the size of a pixel there.
float dustShape(float2 q, float3 kind, float px)
{
    float size = dustSize * (0.7 + 0.8 * kind.y);
    float a = 0;

    if(kind.x < 0.45)
    {
        // Soft mote with a faint halo
        float r = max(0.8 * size, px);
        float d2 = dot(q, q) / (r * r);
        a = (exp(-2 * d2) + 0.2 * exp(-0.25 * d2)) * saturate(0.8 * size / r + 0.3);
    }
    else if(kind.x < 0.68)
    {
        // Ragged flake
        float angle = atan2(q.y, q.x);
        float r = 1.8 * size * (1 + 0.3 * sin(3 * angle + 40 * kind.z) + 0.18 * sin(5 * angle + 17 * kind.z));
        float d = length(q * float2(1, 1.6));
        a = 0.8 * (1 - smoothstep(r - px, r + px, d));
    }
    else if(kind.x < 0.88)
    {
        // Curled fibre, tapering to its ends
        float len = 6.5 * size;
        float x = q.x / len;
        float y = q.y - len * ((kind.z - 0.5) * 0.9 * x * x + 0.12 * sin(4 * x + 20 * kind.z));
        float width = 0.4 * size * saturate(1 - x * x);
        float w = max(width, px);
        a = (1 - smoothstep(0.5 * w, 1.5 * w, abs(y))) * step(abs(x), 1) * saturate(width / w + 0.15);
    }
    else
    {
        // Clump of small grains
        float r = max(0.55 * size, px);
        float2 o1 = (kind.yz - 0.5) * 6 * size;
        float2 o2 = float2(kind.z - 0.8, 0.3 - kind.y) * 5 * size;
        float3 d2 = float3(dot(q, q), dot(q - o1, q - o1), dot(q - o2, q - o2)) / (r * r);
        a = saturate(dot(exp(-1.5 * d2), float3(1, 0.8, 0.6)));
    }

    return a;
}

// Total dust opacity along the ray from the camera, up to maxDist
float dustAlong(float3 rd, float maxDist, float pixel)
{
    rd = normalize(rd + 0.00001);
    float3 origin = (eyepos - dustDrift * time) / dustCell;
    float3 cell = floor(origin);
    float3 dir = sign(rd);
    float3 tDelta = 1 / max(abs(rd), 0.0001);
    float3 tNext = (dir * (cell - origin) + 0.5 * dir + 0.5) * tDelta;
    float limit = min(maxDist, dustRange) / dustCell;
    float entry = 0;
    float total = 0;

    [loop] for(int i = 0; i < 32; i++)
    {
        if(entry > limit || total > 0.95)
            break;

        float3 kind = hash3(cell + 71.7);
        if(hash3(cell).x < dustAmount)
        {
            float3 place = hash3(cell + 19.3);
            float3 sway = 0.07 * sin(time * (0.3 + 0.4 * place) + 6.2831853 * place.zxy);
            float3 rel = cell + 0.28 + 0.44 * place + sway - origin;
            float t = dot(rel, rd);
            float dist = t * dustCell;

            if(t > 0 && t < limit)
            {
                float3 offset = (rd * t - rel) * dustCell;
                float3 axis = hash3(cell + 43.1) - 0.5;
                axis = normalize(axis - rd * dot(axis, rd) + 0.0001);
                float2 q = float2(dot(offset, axis), dot(offset, cross(rd, axis)));

                float fade = smoothstep(20, 70, dist) * (1 - smoothstep(0.6 * dustRange, dustRange, dist));
                float a = dustShape(q, kind, dist * pixel) * fade * dustOpacity;
                total += (1 - total) * a;
            }
        }

        entry = min(tNext.x, min(tNext.y, tNext.z));
        float3 axisStep = step(tNext, tNext.yzx) * step(tNext, tNext.zxy);
        cell += axisStep * dir;
        tNext += axisStep * tDelta;
    }

    return total;
}

// Distance the ray can travel before it meets the scene or the water surface
float dustLimit(float3 v, float depth)
{
    float3 rd = normalize(v);
    float maxDist = depth * length(v);
    if(rd.z > 0)
        maxDist = min(maxDist, max(0, waterlevel - eyepos.z) / rd.z);
    return maxDist;
}

float4 rays(float2 tex : TEXCOORD0) : COLOR
{
    float2 screen = tex;
    float2 wobble = 0.01 * (2 * tex3D(s2, float3(0.25*tex, 0.2*time)).rg - 1);
    wobble *= 1 - pow(2*tex - 1, 32);
    tex += wobble;

    float4 c = sample0(s0, tex);
    float d = sample0(s1, tex).r;
    float3 v = toWorld(tex);
    float3 ray = toWorld(screen);
    float maxDist = dustLimit(ray, d);
    float3 e = float3(0.1, 0.1, 1) * eyepos;
    float2 r;
    
    d = min(d, -eyepos.z/max(1e-5, v.z));
    v = v / length(v.xy);
    r = -sunpos.xy - v.xy * dot(-sunpos.xy, v.xy);

    float3 shellpos = e + 800 * v;
    shellpos.xy += 0.8 * r * shellpos.z;
    float rayz = fetch(shellpos, min(eyepos.z, 400)) * saturate(d/800) * 0.294;
    
    float3 shellpos2 = e + 1400 * v;
    shellpos2.xy += 1.0 * r * shellpos2.z;
    rayz += fetch(shellpos2, 2*eyepos.z) * saturate(d/800 - 1) * 0.132;
    
    float3 shellpos3 = e + 2000 * v;
    shellpos3.xy += 1.2 * r * shellpos3.z;
    rayz += fetch(shellpos3, 3*eyepos.z) * saturate(d/800 - 2) * 0.065;

    // Dust catches the light, more so inside the rays
    float dustMask = dustAlong(ray, maxDist, 2 * rcpres.x / mproj[0][0]);
    float3 dustColour = lightcolour.rgb * (0.12 + 0.6 * lf) * (1 + 5 * rayz);
    c.rgb = lerp(c.rgb, 0.4 * c.rgb + dustColour, dustMask);

    return c + rayz * lf * lightcolour;
}

technique T0  < string MGEinterface = "MGE XE 0"; string category = "scene"; >
{
    pass { PixelShader = compile ps_3_0 rays(); }
}
