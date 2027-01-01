
// XE Mod Water.fx
// Water plane rendering. Core mod for MGE XE, G7 fork.
// Long fixed-direction swell with foam on the moving crests, stock MGE XE colour.
// Recommended: Dynamic ripples on, wave height 40.

//------------------------------------------------------------
// Samplers, clamping mode

sampler sampReflect = sampler_state { texture = <tex0>; minfilter = linear; magfilter = linear; mipfilter = none; addressu = clamp; addressv = clamp; };
sampler sampRefract = sampler_state { texture = <tex2>; minfilter = linear; magfilter = linear; mipfilter = none; addressu = clamp; addressv = clamp; };

//------------------------------------------------------------
// Water colour and clarity, set in game by the Water Adjuster mod

#include "XE Mod Water Settings.fx"

//------------------------------------------------------------
// Tweakables

static const float3 waterTint = float3(1, 1, 1);  // multiplies the stock water colour
static const float waveScale = 1.0;       // swell height, 0 to 1.2
static const float waveDetail = 0.6;      // small ripple strength
static float2 swellDir = float2(0.80, 0.60);  // swell direction without a shore map; the map carries its own
static const float swellLength = 5200;    // distance between the main crests
static const float swellSpeed = 0.45;     // 1 is real deep water speed, lower is lazier. Match it in XE Mod Caustics.fx
static const float swellShading = 3.8;    // how strongly the long waves show in reflections
static const float swellLift = 4.5;       // height of the moving surface, relative to the MGE wave height
static const float swellContrast = 0.16;  // darker troughs and lighter crests, 0 disables
static const float faceShadow = 0.6;     // dark wave face in front of each crest, 0 disables
static const float crestSharpness = 2.7;  // 1.6 is rounded, higher gives pointed crests and wide troughs
static const float swellFoam = 0.6;       // foam on open-water swell crests, 0 disables
static const float foamFade = 250;        // how far behind a crest its foam reaches (units) before fading out
static const float surfWidth = 1000;      // distance from the coast where waves collapse into surf
static const float surfLasts = 0.75;       // how long surf foam stays, as a share of the time between waves
static const float lipFoam = 1.1;         // thick bright foam on top of the crest
static const float webFoam = 1.4;          // blocky web of foam behind the lip, in patches
static const float tailFoam = 0.57;       // broad faint foam left behind the wave
static const float swashRate = 1;         // how often the wet sand pulses per wave, whole numbers only
static const float crestGlow = 1.0;       // light through wave crests, 0 disables
static const float glitter = 1.0;         // sun sparkle strength
static const float distanceDarkening = 0.55; // how much darker the sea looks from far off, 0 disables
static const float depthGrade = 0.5;      // clearer shallows and deeper blue water, 0 is stock colour
static const float shoreRange = 3500;     // distance from the coast where waves change speed
static const float slowSpeed = 1.1;       // wave speed at the coast, above 1 they speed up as they come in
static const float aeration = 0.2;       // milky green water under broken waves, 0 disables
static const float windSlicks = 0.8;      // long glassy patches on open water, 0 disables
static const float inlandWaves = 0.08;    // wave size left on lakes and rivers
static const float inlandRipple = 0.45;   // small ripple strength there, 1 matches the sea
static const float inlandVisibility = 500; // how far you see into it (units), smaller is murkier
static const float foamOpacity = 0.85;    // how much the foam hides the water at its thickest
static const float3 clarity = float3(650, 900, 850); // how far red, green, blue light travels

#define SEWER_WAVES     // Sewer waves in Vivec and Molag Mar, costs fps

//------------------------------------------------------------
// Water constants

static const float sunlightFactor = 1 - pow(1 - sunVis, 2);
static const float3 sunColAdjusted = sunCol * sunlightFactor;
static const float3 depthBaseColor = waterTint * (sunColAdjusted * float3(0.03, 0.04, 0.05) + (2 * skyCol + fogColFar) * float3(0.075, 0.08, 0.085));
static const float windFactor = 1.8 / 140;
static const float seaState = 0.4;       // fixed, the waves don't follow the weather
static const float waterLevel = world[3][2]; // The water and caustics passes set the world matrix to a translation by the water level

//------------------------------------------------------------
// Ripple resources. XE Main.fx runs the wave simulation and needs these names.

shared texture tex4, tex5;
shared float3 rippleOrigin;
shared float waveHeight;

sampler sampRain = sampler_state { texture = <tex4>; minfilter = linear; magfilter = linear; mipfilter = linear; addressu = wrap; addressv = wrap; };
sampler sampWave = sampler_state { texture = <tex5>; minfilter = linear; magfilter = linear; mipfilter = linear; bordercolor = 0; addressu = border; addressv = border; };

static const float waveTexResolution = 512;
static const float waveTexWorldSize = waveTexResolution * 2.5;
static const float waveTexRcpRes = 1.0 / waveTexResolution;
static const float playerWaveSize = 12.0 / waveTexWorldSize; // 12 world units radius

//------------------------------------------------------------
// Waves

// Adds one sharp-crested travelling wave. Speed follows deep water dispersion.
// h is the height in -weight..weight, slope is its gradient at a fixed visual steepness.
void addWave(float2 xy, float2 dir, float len, float weight, float warp, inout float h, inout float2 slope)
{
    float k = 6.2831853 / len;
    float phase = dot(dir, xy) * k - sqrt(690 * k) * swellSpeed * time + warp;
    float s, c;
    sincos(phase, s, c);
    float b = saturate(0.5 + 0.5 * s);

    h += weight * (2 * pow(b, crestSharpness) - 0.65);
    slope += dir * (weight * 0.08 * pow(b, 0.6) * c);
}

// Smooth value noise, one cell per unit
float foamNoise(float2 p)
{
    float2 i = floor(p);
    float2 f = p - i;
    f = f * f * (3 - 2 * f);
    i -= 289 * floor(i / 289);
    float4 x = i.x + float4(0, 1, 0, 1);
    float4 a = fmod((x * 34 + 1) * x, 289) + i.y + float4(0, 0, 1, 1);
    float4 h = fmod((a * 34 + 1) * a, 289) / 289;
    return lerp(lerp(h.x, h.y, f.x), lerp(h.z, h.w, f.x), f.y);
}

// Broad, soft noise, drifting with uvw.z. The water texture has none to spare: its alpha
// holds the shore map and the other channels are too finely grained.
float noiseAt(float3 uvw)
{
    float2 p = 5 * float2(0.8 * uvw.x - 0.6 * uvw.y, 0.6 * uvw.x + 0.8 * uvw.y);
    float n = 0.72 * foamNoise(p + uvw.z * float2(2.1, 1.3)) + 0.28 * foamNoise(2.3 * p - uvw.z * float2(1.7, 2.9));
    return 0.445 + 0.4 * (n - 0.5);
}

// Low frequency noise that bends the wave fronts so they don't repeat
float waveWarp(float2 xy)
{
    return 9 * noiseAt(float3(xy / 9000, 0.02 * time));
}

//------------------------------------------------------------
// Shore map, baked by the Shore Map Lua mod into the alpha channel of water_NRM.dds.
// Without it, everything below behaves as open sea.

#define SHORE_WAVES

float shoreTexel(float x)
{
    return floor(255 * tex3Dlod(sampWater3d, float4((x + 0.5) / 256, 0.5 / 256, 31.5 / 32, 0)).a + 0.5);
}

float shoreNumber(float x)
{
    return shoreTexel(x) + 256 * shoreTexel(x + 1);
}

static float3 shoreLayout = float3(3, 5, 256); // tiles across, tiles down, tile size
static float shoreHasBlend = 0; // 0 for a map baked before the sea blend was added

// xy: world origin of the map, zw: its size. All zero when there is no map.
float4 shorePlace()
{
    float4 place = 0;
    if(shoreTexel(0) == 173 && shoreTexel(1) == 86)
    {
        shoreLayout = float3(shoreTexel(10), shoreTexel(11), 256 * shoreTexel(12));
        shoreHasBlend = shoreTexel(15) == 1;
        float angle = shoreNumber(13) * (6.2831853 / 65536);
        swellDir = float2(cos(angle), sin(angle));
        place = 8192 * float4(shoreNumber(2) - 32768, shoreNumber(4) - 32768, shoreNumber(6), shoreNumber(8));
    }
    return place;
}

// The maps are stored as tiles, one per texture slice, each with a one pixel border.
// The shore distance is in slices 0-14 and the wave distance in slices 15-29.
// Position of a world point in the tiled map: texel within its tile, and the tile's slice
float3 shoreTexelPos(float2 xy, float4 place)
{
    float inner = shoreLayout.z - 2;
    float2 p = saturate((xy - place.xy) / max(place.zw, 1)) * shoreLayout.xy * inner;
    float2 tile = min(floor(p / inner), shoreLayout.xy - 1);
    return float3(p - tile * inner + 1, tile.y * shoreLayout.x + tile.x);
}

float shoreValue(float2 xy, float4 place, float firstSlice)
{
    float3 at = shoreTexelPos(xy, place);
    return 255 * tex3Dlod(sampWater3d, float4(at.xy / shoreLayout.z, (firstSlice + at.z + 0.5) / 32, 0)).a;
}

// Blended here rather than by the card, which may filter 8 bit values coarsely enough
// to put steps in the wave crests
float shoreValueSmooth(float2 xy, float4 place, float firstSlice)
{
    float3 at = shoreTexelPos(xy, place);
    float2 t = at.xy - 0.5;
    float2 f = frac(t);
    float4 uv = float4((floor(t) + 0.5) / shoreLayout.z, (firstSlice + at.z + 0.5) / 32, 0);
    float step = 1 / shoreLayout.z;
    float a = tex3Dlod(sampWater3d, uv).a;
    float b = tex3Dlod(sampWater3d, uv + float4(step, 0, 0, 0)).a;
    float c = tex3Dlod(sampWater3d, uv + float4(0, step, 0, 0)).a;
    float d = tex3Dlod(sampWater3d, uv + float4(step, step, 0, 0)).a;
    return 255 * lerp(lerp(a, b, f.x), lerp(c, d, f.x), f.y);
}

struct Coast
{
    float open;     // 1 on the sea, 0 on lakes, rivers and land
    float d;        // distance to the coast
    float range;    // smoothed distance to the coast, which times the waves
    float2 dir;     // direction the waves travel here, toward the coast
    float surf;     // fades out midway between coasts, where waves would have nowhere to come from
    float steady;   // 0 where the distance to the coast levels off, as in inlets and channels
    float nearness; // 1 in the slow water by the coast
};

// How much a spot belongs to the sea, 1 at sea to 0 inland. The map bake spreads it out widely, so
// that sea and inland water turn into each other gradually. One slice holds it for the whole map.
float seaAt(float2 xy, float4 place)
{
    float inner = shoreLayout.z - 2;
    float2 t = saturate((xy - place.xy) / max(place.zw, 1)) * inner + 0.5;
    float2 f = frac(t);
    float4 uv = float4((floor(t) + 0.5) / shoreLayout.z, 30.5 / 32, 0);
    float step = 1 / shoreLayout.z;
    float a = tex3Dlod(sampWater3d, uv).a;
    float b = tex3Dlod(sampWater3d, uv + float4(step, 0, 0, 0)).a;
    float c = tex3Dlod(sampWater3d, uv + float4(0, step, 0, 0)).a;
    float d = tex3Dlod(sampWater3d, uv + float4(step, step, 0, 0)).a;
    return lerp(lerp(a, b, f.x), lerp(c, d, f.x), f.y);
}

Coast readCoast(float2 xy, float4 place)
{
    Coast c;
    c.open = 1;
    c.d = 100000;
    c.range = 0;
    c.dir = swellDir;
    c.surf = 1;
    c.steady = 1;
    c.nearness = 0;

    if(place.z > 0)
    {
        float2 dx = xy + float2(600, 0), dy = xy + float2(0, 600);
        float v = shoreValue(xy, place, 0);
        float2 toSea = float2(shoreValue(dx, place, 0), shoreValue(dy, place, 0)) - v;
        float far = shoreValueSmooth(xy, place, 15);
        float2 rise = (float2(shoreValueSmooth(dx, place, 15), shoreValueSmooth(dy, place, 15)) - far) * (160.0 / 600);

        c.open = lerp(smoothstep(6, 30, v), seaAt(xy, place), shoreHasBlend);
        c.d = 40 * max(v - 32, 0);
        c.range = 160 * far - 2000;
        float steep = length(rise);
        c.dir = -rise / max(steep, 0.7); // shrinks to nothing between coasts instead of flipping
        c.nearness = c.open * (1 - smoothstep(0.35 * shoreRange, shoreRange, c.d));

        // Waves are timed by the distance to the coast. Where it levels off, between coasts or in
        // a narrow inlet, crests would stall or close into rings, so there are none there.
        c.steady = smoothstep(0.4, 0.8, steep);
        c.surf = c.steady;
        c.surf *= 1 - smoothstep(28000, 36000, c.range);
        c.surf *= lerp(1, saturate((c.d - 350) / 1450), c.open); // sea waves die away before the beach
    }

    return c;
}

// Wave speed and crest spacing relative to deep water
float waveSlowing(Coast c)
{
    return lerp(slowSpeed, 1, smoothstep(0, shoreRange, c.d));
}

// Phase of the main swell. The geometry, shading, foam and wet sand all use it.
// With a shore map it is timed by distance to the coast, so crests always move toward land,
// closing up as they slow in the shallows.
float edgePhase(float2 xy, Coast c, float warp)
{
    float k = 6.2831853 / swellLength;
    float travel = dot(swellDir, xy);

    if(c.d < 100000)
    {
        float t = saturate(c.range / shoreRange);
        float slowed = shoreRange / (1 - slowSpeed) * log(lerp(slowSpeed, 1, t) / slowSpeed);
        float ahead = c.range < 0 ? c.range / slowSpeed : slowed + max(c.range - shoreRange, 0);
        travel = -ahead;
    }

    return travel * k - sqrt(690 * k) * swellSpeed * time + (0.1 + 0.3 * saturate(c.range / shoreRange)) * warp;
}

// Waves come in groups: stretches of each crest stand taller than others
float waveSet(float2 xy, Coast c)
{
    float3 p = float3(xy / 6000, 0.008 * time);
    return smoothstep(0.36, 0.55, noiseAt(p));
}

void addSeaWaves(float2 xy, Coast c, float warp, inout float h, inout float2 slope)
{
    float mainH = 0;
    float2 mainSlope = 0;

    // The main swell steepens and crowds together as it slows near the coast
    float s, co;
    sincos(edgePhase(xy, c, warp), s, co);
    float b = saturate(0.5 + 0.5 * s);
    float sharp = crestSharpness + 0.5 * c.nearness;
    float size = lerp(0.7, 1.3, waveSet(xy, c)) * c.surf;
    mainH += 0.68 * size * (2 * pow(b, sharp) - 0.65);
    mainSlope += c.dir * (0.68 * size * 0.08 * pow(b, 0.6) * co / sqrt(waveSlowing(c)));

    // Lighter crossing waves break up the sea where there is no shore map to steer by
    float2 side = float2(-swellDir.y, swellDir.x);
    float crossing = c.d < 100000 ? 0 : 1;
    addWave(xy, normalize(swellDir + 0.16 * side), 0.66 * swellLength, 0.14 * crossing, 0.35 * warp, mainH, mainSlope);
    addWave(xy, normalize(swellDir - 0.22 * side), 0.41 * swellLength, 0.06 * crossing, 0.6 * warp, mainH, mainSlope);

    float open = lerp(inlandWaves, 1, c.open);
    h += open * mainH;
    slope += open * mainSlope;
}

#ifdef SEWER_WAVES
// TODO: Feed from Lua - waterfalls etc?
// Variation of harlanrm's Vivec and Molag Mar sewer waves, ported by abot, optimizations by vtastek
// Two positions per entry: x1, y1, x2, y2
static const float4 wLoc[35] =
{
    {19160,-86825,46500,-81930}, {31475,-104345,32165,-76700}, {19160,-81900,20260,-80775}, {20300,-87915,24125,-80775},
    {24225,-87915,25275,-86700}, {25275,-81850,25550,-95230}, {25550,-91390,25550,-88840}, {25550,-84940,26300,-81750},
    {26300,-77825,26630,-89955}, {26650,-96365,26700,-83850}, {27185,-90260,27625,-82800}, {27635,-76700,31180,-96925},
    {31200,-103770,31540,-83850}, {31615,-96365,31765,-90260}, {31895,-89955,32150,-82800}, {32675,-95020,32675,-91785},
    {32675,-88690,32675,-85300}, {32975,-95365,32975,-91190}, {32975,-89110,32975,-84720}, {33450,-81635,33450,-77945},
    {34095,-96365,34120,-90260}, {34175,-104345,34480,-83850}, {34585,-89955,34640,-96925}, {34695,-103770,38500,-89955},
    {38965,-96365,38980,-83850}, {39060,-90260,40100,-95300}, {40100,-91395,40100,-88790}, {40100,-84900,40400,-86900},
    {40400,-81955,41350,-87915}, {41475,-80775,45300,-87915}, {45480,-80775,46500,-86790}, {107090,-63820,114215,-59905},
    {113110,-64890,107090,-59875}, {108085,-58800,108110,-64890}, {113170,-58800,114215,-63780}
};

#endif

// The sewer loop runs first in each pixel shader, while few registers are in use
float getSewerWaves(float2 xy, float dist)
{
    float sewnorm = 0;
#ifdef SEWER_WAVES
    [branch] if(dist < 7200 && sunCol.r > 0.003)
    {
        // Unrolled: a loop can't index the list without using up the temporary registers
        [unroll] for(int i = 0; i < 35; i++)
        {
            float4 offset = xy.xyxy - wLoc[i];
            float2 d2 = float2(dot(offset.xy, offset.xy), dot(offset.zw, offset.zw));
            float2 ring = sin(fmod(sqrt(d2), 128) / 20.371832716 - (time * 1.2)) / max(d2 / 20480, 4);
            sewnorm += ring.x + ring.y;
        }
    }
#endif
    return sewnorm;
}

float3 getFinalWaterNormal(float2 xy, float dist, float2 swellSlope, float sewnorm) : NORMAL
{
    float t = 0.4 * time;

    // Three layers of detail drifting in different directions
    float2 farN = tex3D(sampWater3d, float3(xy / 3900, t * 0.5)).rg - 0.5;
    float2 midN = tex3D(sampWater3d, float3((xy + float2(31, 17) * time) / 850, t * 0.8)).rg - 0.5;
    float2 nearN = tex3D(sampWater3d, float3((xy - float2(13, 29) * time) / 290, t)).rg - 0.5;
    float2 detail = 2 * lerp(0.65 * midN + 0.55 * nearN, farN, saturate(dist / 8000));
    detail *= waveDetail * lerp(0.75, 1.25, seaState);

    // Wind leaves long streaks of smoother water
    float2 slickPos = float2(dot(xy, swellDir) / 9000, dot(xy, float2(-swellDir.y, swellDir.x)) / 1900);
    detail *= 1 - windSlicks * smoothstep(0.43, 0.53, noiseAt(float3(slickPos, 0.004 * time)));

#ifdef DYNAMIC_RIPPLES
    // Rain and player ripples
    detail += tex2Dlod(sampRain, float4(xy / 527, 0, 0)).ba;
    detail += tex2Dlod(sampWave, float4((xy - rippleOrigin.xy) / waveTexWorldSize, 0, 0)).ba;
#endif

    detail += sewnorm;

    return normalize(float3(detail - swellSlope, 1));
}

#ifndef FILTER_WATER_REFLECTION

float3 getProjectedReflection(float4 tex)
{
    return tex2Dproj(sampReflect, tex).rgb;
}

#else

float3 getProjectedReflection(float4 tex)
{
    float4 radius = 0.006 * saturate(0.11 + tex.w/6000) * tex.w * float4(1, rcpRes.y/rcpRes.x, 0, 0);

    float3 reflected = tex2Dproj(sampReflect, tex);
    reflected += tex2Dproj(sampReflect, tex + radius*float4(0.60, 0.10, 0, 0));
    reflected += tex2Dproj(sampReflect, tex + radius*float4(0.30, -0.21, 0, 0));
    reflected += tex2Dproj(sampReflect, tex + radius*float4(0.96, -0.03, 0, 0));
    reflected += tex2Dproj(sampReflect, tex + radius*float4(-0.40, 0.06, 0, 0));
    reflected += tex2Dproj(sampReflect, tex + radius*float4(-0.70, 0.18, 0, 0));
    reflected /= 6.0;

    return reflected.rgb;
}

#endif

//------------------------------------------------------------
// Water shader

struct WaterVertOut
{
    float4 position : POSITION;
    float4 pos : TEXCOORD0;
    float4 screenpos : TEXCOORD1;
    float4 screenposclamp : TEXCOORD2;
};

float4 toScreen(float4 clip)
{
    return float4(0.5 * (1 + rcpRes) * clip.w + float2(0.5, -0.5) * clip.xy, clip.zw);
}

WaterVertOut WaterVS (in float4 pos : POSITION)
{
    WaterVertOut OUT;
    OUT.pos = mul(pos, world);
    float lift = 0;

#ifdef DYNAMIC_RIPPLES
    // Only the long waves move geometry; the mesh is too coarse for short ones
    float2 slope = 0;
    float warp = waveWarp(OUT.pos.xy);
    Coast coast = readCoast(OUT.pos.xy, shorePlace());
    addSeaWaves(OUT.pos.xy, coast, warp, lift, slope);
    float chopHeight = 0;
    addWave(OUT.pos.xy, float2(0.45, 0.89), 730, 0.04, 2.3 * warp, chopHeight, slope);
    lift += chopHeight * coast.open;

    // Flatten far away, and when the camera is close to the surface so it can't see under
    float dist = length(eyePos.xyz - OUT.pos.xyz);
    float amplitude = min(0.5 * waveHeight * min(waveScale, 1.2) * swellLift, 150);
    float cameraRoom = saturate((abs(eyePos.z - waterLevel) - 8) / max(40, 1.6 * amplitude));
    float fade = saturate(1 - dist/13000) * saturate(dist/200) * cameraRoom;
    fade *= lerp(0.5, 1, saturate(coast.d / 600)); // gentler right at the beach
    lift *= amplitude * fade;
    OUT.pos.z += lift;
#else
    OUT.pos.z -= 0.1;
#endif

    OUT.position = mul(mul(OUT.pos, view), proj);
    OUT.screenpos = toScreen(OUT.position);

    // Clamp reflection point to be above surface
    float4 clampedPos = OUT.pos - float4(0, 0, abs(lift), 0);
    OUT.screenposclamp = toScreen(mul(mul(clampedPos, view), proj));

    return OUT;
}

// Swell slope and height for per-pixel shading. longSlope carries further than the chop.
void getSwell(float2 xy, float dist, Coast coast, out float h, out float2 slope, out float2 longSlope, out float warp)
{
    h = 0;
    longSlope = 0;
    float2 chop = 0;
    warp = waveWarp(xy);
    addSeaWaves(xy, coast, warp, h, longSlope);
    addWave(xy, float2(0.45, 0.89), 730, 0.06, 2.3 * warp, h, chop);
    addWave(xy, float2(0.93, -0.37), 410, 0.04, 3.1 * warp, h, chop);

    // Calm in the distance to avoid shimmer
    float wind = lerp(0.8, 1.2, seaState);
    longSlope *= swellShading * wind * saturate(1 - dist / 40000);
    chop *= wind * saturate(1 - dist / 10000) * lerp(0.35, 1, coast.open);

#ifdef DYNAMIC_RIPPLES
    // No shaded swell or whitecaps where the wave height is zero, such as interiors
    float swellAmount = saturate(waveHeight / 8);
    h *= swellAmount;
    longSlope *= swellAmount;
    chop *= swellAmount;
#endif

    slope = longSlope + chop;
}

// Noise at a given feature size, rotated to hide its grid, fading out before it can shimmer
float foamOctave(float2 xy, float size, float2 turn, float pixel)
{
    float2 q = float2(dot(xy, turn), dot(xy, float2(-turn.y, turn.x))) / size;
    return lerp(foamNoise(q), 0.5, saturate(1.5 * pixel / size - 0.5));
}

// Scattered round cells: x is the distance to the nearest centre, y a random number for that cell
float2 foamCell(float2 p)
{
    float2 i = floor(p - 0.5);
    float2 k = i - 289 * floor(i / 289);
    float4 x = k.x + float4(0, 1, 0, 1);
    float4 a = fmod((x * 34 + 1) * x, 289) + k.y + float4(0, 0, 1, 1);
    float4 h = fmod((a * 34 + 1) * a, 289) / 289;
    float4 dx = i.x + float4(0, 1, 0, 1) + 0.1 + 0.8 * h - p.x;
    float4 dy = i.y + float4(0, 0, 1, 1) + 0.1 + 0.8 * frac(h * 41) - p.y;
    float4 d = dx * dx + dy * dy;
    float2 low = d.x < d.y ? float2(d.x, h.x) : float2(d.y, h.y);
    float2 high = d.z < d.w ? float2(d.z, h.z) : float2(d.w, h.w);
    float2 best = low.x < high.x ? low : high;
    return float2(sqrt(best.x), frac(best.y * 17));
}

// Angular cell walls: 0 on the line between two cells, rising towards their middles
float foamNet(float2 p)
{
    float2 i = floor(p - 0.5);
    float2 k = i - 289 * floor(i / 289);
    float4 x = k.x + float4(0, 1, 0, 1);
    float4 a = fmod((x * 34 + 1) * x, 289) + k.y + float4(0, 0, 1, 1);
    float4 h = fmod((a * 34 + 1) * a, 289) / 289;
    float4 dx = i.x + float4(0, 1, 0, 1) + 0.2 + 0.6 * h - p.x;
    float4 dy = i.y + float4(0, 0, 1, 1) + 0.2 + 0.6 * frac(h * 41) - p.y;
    float4 d = dx * dx + dy * dy;
    float2 low = float2(min(d.x, d.y), min(d.z, d.w));
    float2 high = float2(max(d.x, d.y), max(d.z, d.w));
    float first = min(low.x, low.y);
    float second = min(max(low.x, low.y), min(high.x, high.y));
    return sqrt(second) - sqrt(first);
}

float4 WaterPS(in WaterVertOut IN): COLOR0
{
    float3 EyeVec = IN.pos.xyz - eyePos.xyz;
    float dist = length(EyeVec);
    EyeVec /= dist;

    float sewer = getSewerWaves(IN.pos.xy, dist);
    float4 place = shorePlace();

    float4 fog = fogColourWater(EyeVec, dist);
    float3 depthColor = fogApply(depthBaseColor, fog);

    float swellHeight;
    float2 swellSlope, longSlope;
    float warp;
    Coast coast = readCoast(IN.pos.xy, place);
    getSwell(IN.pos.xy, dist, coast, swellHeight, swellSlope, longSlope, warp);
    float3 normal = getFinalWaterNormal(IN.pos.xy, dist, swellSlope, sewer);

    // Lakes, rivers and swamps: calmer, browner and murkier than the sea
    float inland = 1 - coast.open;
    normal = normalize(float3(normal.xy * lerp(1, inlandRipple, inland), normal.z));

    float2 reffactor = (windFactor * dist + 0.1) * normal.xy;

    // Water thickness along the view ray, and straight down
    float viewCos = dot(EyeVec, float3(view[0][2], view[1][2], view[2][2]));
    float flatDepth = max(0, tex2Dproj(sampDepth, IN.screenpos).r - IN.screenpos.w);
    float path = flatDepth / viewCos;
    float vdepth = path * max(0, -EyeVec.z);

    // Refraction, fading in the distortion at the shore
    float4 newscrpos = IN.screenpos + saturate(flatDepth / 100) * float4(reffactor.yx, 0, 0);
    float depth = tex2Dproj(sampDepth, newscrpos).r - IN.screenpos.w;

    // Don't smear objects in front of the water into it
    if(depth <= 0)
    {
        newscrpos = IN.screenpos;
        depth = flatDepth;
    }

    // Absorption per colour channel
    float farAway = smoothstep(2500, 16000, dist);
    float waterClarity = lerp(seaClarity, otherClarity, inland);
    float3 through = 0.85 * exp(-(depth / viewCos) / (clarity * waterClarity)) * (1 - 0.8 * farAway);
    through *= lerp(1, exp(-(depth / viewCos) / (inlandVisibility * otherClarity)), inland);
    float deepness = saturate(depth / 900);
    // A broad stretch of sea seen from a distance looks deeper and darker than water up close.
    // Darkening and tint apply to the water itself, before fog, so it still fades into the horizon.
    float dim = 1 - distanceDarkening * farAway * (1 - inland);
    // The colour picked in Water Adjuster is how deep water looks at midday. The light of the
    // scene darkens and lightly tints it from there.
    float3 sceneLight = 0.3 * sunColAdjusted + 0.35 * (2 * skyCol + fogColFar);
    float brightness = dot(sceneLight, float3(0.3, 0.55, 0.15));
    float3 waterColour = lerp(seaColour, otherColour, inland);
    float3 litColour = waterColour * lerp(float3(brightness, brightness, brightness), sceneLight, 0.3);
    float3 deepColor = fogApply(litColour * dim, fog);
    float3 bedColor = tex2Dproj(sampRefract, newscrpos).rgb * lerp(1, lerp(float3(0.9, 1.12, 1.08), float3(0.98, 1.04, 0.95), inland), depthGrade * (1 - deepness) * fog.a);
    // and its hue carries into the shallows
    float3 hue = min(waterColour / max(dot(waterColour, float3(0.3, 0.55, 0.15)), 0.04), 2);
    bedColor *= lerp(1, hue, 0.25 * saturate(depth / 300) * fog.a);
    float3 refracted = lerp(deepColor, bedColor, through);

    // Reflection
    float3 reflected = getProjectedReflection(IN.screenposclamp - float4(2.1 * reffactor.x, -abs(reffactor.y), 0, 0));
    reflected = lerp(fog.rgb, reflected * dim, fog.a);

    // Smooth out high frequencies at a distance
    float3 adjustnormal = lerp(float3(0, 0, 0.1), normal, pow(saturate(1.05 * fog.a), 2));
    adjustnormal = lerp(adjustnormal, float3(0, 0, 1.0), (1 + EyeVec.z) * (1 - saturate(1 / (dist / 1000 + 1))));

    // Put the long swell back into distant reflections, which the smoothing above removes
    adjustnormal = normalize(adjustnormal);
    adjustnormal.xy -= 0.6 * longSlope * saturate(dist / 8000);

    // Schlick fresnel
    float fresnel = 0.02 + 0.98 * pow(1 - saturate(dot(-EyeVec, normalize(adjustnormal))), 5);
    fresnel *= 1 - 0.75 * saturate(dist / 8000); // distant water keeps its own colour
    float3 result = lerp(refracted, reflected, fresnel);

    // Light scattering through wave crests
    float towardSun = saturate(dot(normalize(EyeVec.xy + 0.0001), normalize(sunPos.xy + 0.0001)));
    float glow = saturate(swellHeight) * (0.35 + 0.65 * towardSun * towardSun) * lerp(0.6, 1, seaState);
    result += crestGlow * waterTint * float3(0.04, 0.16, 0.12) * sunColAdjusted * glow * (1 - fresnel) * fog.a;

    // Sun glint
    float vdotr = saturate(1.0025 * dot(-EyeVec, reflect(-sunPos, normal)));
    float roughness = saturate(dist / 9000);
    float sparkle = pow(vdotr, lerp(500, 90, roughness)) * lerp(2.2, 0.9, roughness);
    float3 spec = sunColAdjusted * (glitter * sparkle + 0.07 * pow(vdotr, 4));
    result += spec * fog.a;

    // Soft water edge
    float3 behind = tex2Dproj(sampRefract, IN.screenpos).rgb;
    result = lerp(behind, result, smoothstep(0, 7, vdepth));

    // Foam is a fine lace of bubbles whose holes widen as it ages, gently stirred so that
    // the cells don't look regular
    float pixel = length(fwidth(IN.pos.xy));
    float2 swirl = float2(foamOctave(IN.pos.xy + float2(5, 3) * time, 70, float2(0.921, 0.39), pixel),
                          foamOctave(IN.pos.yx - float2(4, 6) * time, 55, float2(0.6, -0.8), pixel)) - 0.5;
    float lobes = foamOctave(IN.pos.xy + 6 * time, 88, float2(0.825, 0.565), pixel) - 0.5;
    float tips = foamOctave(IN.pos.xy - 5 * time, 27, float2(0.454, 0.891), pixel) - 0.5;
    float coarse = foamCell((IN.pos.xy + 48 * swirl + float2(3, -2) * time) / 34).x;
    float fine = foamCell((IN.pos.yx + 30 * swirl + float2(-4, 3) * time) / 12).x;
    float patchy = saturate((noiseAt(float3(IN.pos.xy / 700, 0.05 * time)) - 0.3) / 0.3);

    float phase = edgePhase(IN.pos.xy, coast, warp);

    // Relief that still reads under flat light
    result *= 1 + swellContrast * clamp(swellHeight, -1, 1) * fog.a * fog.a;

    // Breaking crests. Distance behind the crest is in world units, negative in front.
    float waveLength = swellLength * waveSlowing(coast);
    float fromCrest = (frac((1.5707963 - phase) / 6.2831853 + 0.15) - 0.15) * waveLength;

    // Crests break in short separate stretches that taper away at both ends
    float stretch = smoothstep(0.41, 0.52, noiseAt(float3(IN.pos.xy / 4200, 0.012 * time)));
    float breaking = saturate(stretch + 0.2 * coast.nearness * stretch) * coast.surf * coast.open;
    breaking *= saturate(swellFoam / 0.6) * smoothstep(40, 220, vdepth);
#ifdef DYNAMIC_RIPPLES
    breaking *= saturate(waveHeight / 8);
#endif

    // Surf: where a wave collapses near a sea coast, its foam stays on all the water it passes over
    float surf = coast.open * coast.steady * step(1, place.z) * saturate((surfWidth - coast.d) / (0.5 * surfWidth));
    float ragged = noiseAt(float3(IN.pos.xy / 520, 0.04 * time)) - 0.5;

    float edge = fromCrest + 60 * (foamOctave(IN.pos.xy, 230, float2(0.6, 0.8), pixel) - 0.5)
                           + 16 * lobes + 9 * tips + 220 * ragged * surf;
    float crestEdge = 2.5 + 0.005 * dist;
    float crestLead = smoothstep(-crestEdge, crestEdge, edge);
    float behind1 = max(edge, 0);

    // Short veil on open water, also used for the milky water below
    float reachBack = foamFade * (0.25 + 0.75 * breaking) * (0.7 + 0.6 * patchy) * (1 - 0.65 * coast.nearness);
    float wakeAge = saturate(edge / max(reachBack, 1));
    float wake = crestLead * (1 - wakeAge) * (1 - wakeAge);

    // Everything below hangs off the same front: lip first, web behind it, faint tail last
    float carried = max(surf, sqrt(breaking));
    float fresh = 1 - saturate(edge / (surfLasts * waveLength));
    float lasting = lerp(wake, crestLead * fresh, surf);
    float roller = exp(-behind1 / 110);

    // Thick clumps on top of the crest, heavier as the wave nears the coast
    float clump = saturate(0.5 + 2.2 * lobes + 1.4 * tips);
    float lipWidth = 14 + 30 * breaking + surf * (20 + 90 * clump * clump);
    float lip = crestLead * exp(-behind1 / lipWidth) * carried;

    // Blocky cells, like the caustic net on a sea bed
    float net = foamNet((IN.pos.xy + 34 * swirl + 14 * float2(lobes, tips) + float2(5, -3) * time) / 180);
    float netWidth = saturate(edge / (0.5 * surfLasts * waveLength));
    float wall = 0.4 - 0.26 * netWidth; // walls thin out as the foam ages
    float web = 1 - smoothstep(0.4 * wall, wall + pixel / 180, net);
    web = lerp(web, 0.3, saturate(pixel / 50 - 0.5));
    float webPatch = smoothstep(0.3, 0.8, patchy + 0.9 * ragged);
    float webBand = web * webPatch * sqrt(lasting) * carried * smoothstep(0, 50, edge) * (1 - netWidth * netWidth);

    // Speckled with small round holes that open up as the foam thins
    float speck = 0.62 * fine + 0.45 * coarse;
    float grain = smoothstep(0.35, 0.8, speck);
    grain = lerp(grain, 0.5, saturate(pixel / 14 - 0.5));

    float lipThick = saturate(1.5 * lip);
    float holeSize = 0.95 * (1 - lipThick);
    float holeEdge = 0.05 + pixel / 14;
    float cover = smoothstep(holeSize - holeEdge, holeSize + holeEdge, speck);
    cover = lerp(cover, lipThick, saturate(pixel / 14 - 0.5));

    float lipAlpha = lipFoam * cover * smoothstep(0.02, 0.4, lipThick);
    float webAlpha = webFoam * webBand * (0.6 + 0.6 * grain);
    float tailAlpha = tailFoam * lasting * carried * (0.5 + 0.7 * grain) * (0.75 + 0.5 * patchy) * (1 - 0.35 * webPatch);
    float foamAlpha = max(lipAlpha, max(webAlpha, tailAlpha)) * smoothstep(0, 1.5, vdepth);

    // Air stirred into the water under a broken wave shows as milky green
    float3 lightOnWater = saturate(0.8 * sunAmb + 0.5 * sunColAdjusted + 0.15 * skyCol);
    float milk = 0.6 * aeration * breaking * wake * (0.2 + 1.3 * patchy) * saturate(1 - dist / 20000);
    milk = saturate(milk + aeration * lasting * surf);
    result = lerp(result, fogApply(lightOnWater * float3(0.16, 0.38, 0.36), fog), milk * fog.a);

    // Shade the face in front of the lip to show the wave's shape
    float crestFace = smoothstep(-260, -90, edge) * (1 - smoothstep(-2 * crestEdge - 20, 0, edge));
    result *= 1 - 0.3 * faceShadow * crestFace * breaking * fog.a * fog.a;

    // Takes on the colour of the light, brightest along the lip
    float3 lit = saturate(0.8 * sunAmb + 0.55 * sunColAdjusted + 0.15 * skyCol);
    float level = dot(lit, float3(0.3, 0.5, 0.2));
    float3 foamColor = lerp(float3(level, level, level), lit, 0.55) * (0.8 + 0.25 * fine + 0.25 * lipAlpha);
    float alpha = foamAlpha * foamOpacity;
    result = lerp(result, fogApply(saturate(foamColor), fog), saturate(alpha) * fog.a * saturate(1 - (dist - 12000) / 8000));

    return float4(result, 1);
}

float4 UnderwaterPS(in WaterVertOut IN): COLOR0
{
    // Calculate eye vector
    float3 EyeVec = IN.pos.xyz - eyePos.xyz;
    float dist = length(EyeVec);
    EyeVec /= dist;

    // Special case fog, avoid fog offset
    float fog = saturate(exp(-dist / 4096));

    // Calculate water normal
    float sewer = getSewerWaves(IN.pos.xy, dist);
    float swellHeight;
    float2 swellSlope, longSlope;
    float warp;
    getSwell(IN.pos.xy, dist, readCoast(IN.pos.xy, shorePlace()), swellHeight, swellSlope, longSlope, warp);
    float3 normal = -getFinalWaterNormal(IN.pos.xy, dist, swellSlope, sewer);

    // Reflection / refraction pixel distortion factor, wind strength increases distortion
    float2 reffactor = 2 * (windFactor * dist + 0.1) * normal.xy;

    // Distort refraction
    float4 newscrpos = IN.screenpos + float4(2 * -reffactor.xy, 0, 0);
    float3 refracted = tex2Dproj(sampRefract, newscrpos).rgb;
    refracted = lerp(fogColFar, refracted, exp(-dist / 500));

    // Sample reflection texture
    float3 reflected = getProjectedReflection(IN.screenpos - float4(2.1 * reffactor.x, -abs(reffactor.y), 0, 0));

    // Fresnel equation, including total internal reflection
    float fresnel = pow(saturate(1.12 - 0.65 * dot(-EyeVec, normal)), 8);
    float3 result = lerp(refracted, reflected, fresnel);

    // Sun refraction
    float refractsun = dot(-EyeVec, normalize(-sunPos + normal));
    float3 spec = sunColAdjusted * pow(refractsun, 6) * fog;

    return float4(result + spec, 1);
}
