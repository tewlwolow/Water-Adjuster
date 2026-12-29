
// XE Mod Water.fx
// Water plane rendering. Core mod for MGE XE, G7 fork.
// Long fixed-direction swell with foam on the moving crests, stock MGE XE colour.
// Recommended: Dynamic ripples on, wave height 40.

//------------------------------------------------------------
// Samplers, clamping mode

sampler sampReflect = sampler_state { texture = <tex0>; minfilter = linear; magfilter = linear; mipfilter = none; addressu = clamp; addressv = clamp; };
sampler sampRefract = sampler_state { texture = <tex2>; minfilter = linear; magfilter = linear; mipfilter = none; addressu = clamp; addressv = clamp; };

//------------------------------------------------------------
// Tweakables

static const float3 waterTint = float3(1, 1, 1);  // multiplies the stock water colour
static const float waveScale = 1.0;       // swell height, 0 to 1.2
static const float waveDetail = 0.6;      // small ripple strength
static const float2 swellDir = float2(0.80, 0.60);  // direction the swell travels (east, north), unit length
static const float swellLength = 5200;    // distance between the main crests
static const float swellSpeed = 0.45;     // 1 is real deep water speed, lower is lazier. Match it in XE Mod Caustics.fx
static const float swellShading = 3.0;    // how strongly the long waves show in reflections
static const float swellLift = 2.5;       // height of the moving surface, relative to the MGE wave height
static const float swellContrast = 0.14;  // darker troughs and lighter crests, 0 disables
static const float faceShadow = 0.35;     // dark wave face in front of each crest, 0 disables
static const float breakerDepth = 260;    // water depth (units) that counts as shore
static const float crestSharpness = 2.3;  // 1.6 is rounded, higher gives pointed crests and wide troughs
static const float swellFoam = 0.6;       // foam on open-water swell crests, 0 disables
static const float trailLength = 0.28;    // how far foam trails behind a crest, in wavelengths
static const float swashFoam = 0.8;       // pulsing foam that rushes up the shore, 0 disables
static const float crestGlow = 1.0;       // light through wave crests, 0 disables
static const float glitter = 1.0;         // sun sparkle strength
static const float depthGrade = 0.5;      // clearer shallows and deeper blue water, 0 is stock colour
static const float shoreRange = 6000;     // distance from the coast where waves start turning toward it
static const float shoreWaveLength = 1800; // distance between crests near the coast
static const float inlandWaves = 0.08;    // wave size left on lakes and rivers
static const float shoreFoam = 0.0;       // constant waterline foam, also rings rocks and roots in shallows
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

// Low frequency noise. The alpha channel holds the shore map, so this reads blue
// and reshapes it to the spread the alpha noise had.
float noiseAt(float3 uvw)
{
    float b = tex3Dlod(sampWater3d, float4(uvw, 0)).b;
    return 0.31 + 0.27 * sqrt(saturate((b - 0.04) / 0.44));
}

// Low frequency noise that bends the wave fronts so they don't repeat
float waveWarp(float2 xy)
{
    return 9 * noiseAt(float3(xy / 9000, 0.02 * time));
}

static const float2 swellSide = float2(-swellDir.y, swellDir.x);

// Phase of the main swell. The geometry, shading and foam must agree on it.
float swellPhase(float2 xy, float warp)
{
    float k = 6.2831853 / swellLength;
    return dot(swellDir, xy) * k - sqrt(690 * k) * swellSpeed * time + 0.2 * warp;
}

// Long waves, all travelling within a few degrees of swellDir
void addLongSwell(float2 xy, float warp, inout float h, inout float2 slope)
{
    float s, c;
    sincos(swellPhase(xy, warp), s, c);
    float b = saturate(0.5 + 0.5 * s);
    h += 0.64 * (2 * pow(b, crestSharpness) - 0.65);
    slope += swellDir * (0.64 * 0.08 * pow(b, 0.6) * c);

    addWave(xy, normalize(swellDir + 0.16 * swellSide), 0.66 * swellLength, 0.14, 0.35 * warp, h, slope);
    addWave(xy, normalize(swellDir - 0.22 * swellSide), 0.41 * swellLength, 0.06, 0.6 * warp, h, slope);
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

static float3 shoreLayout = float3(5, 6, 256); // tiles across, tiles down, tile size

// xy: world origin of the map, zw: its size. All zero when there is no map.
float4 shorePlace()
{
    float4 place = 0;
    if(shoreTexel(0) == 173 && shoreTexel(1) == 84)
    {
        shoreLayout = float3(shoreTexel(10), shoreTexel(11), 256 * shoreTexel(12));
        place = 8192 * float4(shoreNumber(2) - 32768, shoreNumber(4) - 32768, shoreNumber(6), shoreNumber(8));
    }
    return place;
}

// The map is stored as tiles, one per texture slice, each with a one pixel border
float shoreValue(float2 xy, float4 place)
{
    float inner = shoreLayout.z - 2;
    float2 p = saturate((xy - place.xy) / max(place.zw, 1)) * shoreLayout.xy * inner;
    float2 tile = min(floor(p / inner), shoreLayout.xy - 1);
    float2 tc = (p - tile * inner + 1) / shoreLayout.z;
    float slice = tile.y * shoreLayout.x + tile.x;
    return 255 * tex3Dlod(sampWater3d, float4(tc, (slice + 0.5) / 32, 0)).a;
}

struct Coast
{
    float open;     // 1 on the sea, 0 on lakes, rivers and land
    float d;        // distance to the coast
    float2 dir;     // direction toward the coast
    float nearness; // how far the shore waves have taken over from the swell
};

Coast readCoast(float2 xy, float4 place)
{
    Coast c;
    c.open = 1;
    c.d = 100000;
    c.dir = swellDir;
    c.nearness = 0;

    if(place.z > 0)
    {
        float v = shoreValue(xy, place);
        float2 grad = float2(shoreValue(xy + float2(600, 0), place), shoreValue(xy + float2(0, 600), place)) - v;
        c.open = smoothstep(6, 30, v);
        c.d = 40 * max(v - 32, 0);
        c.dir = -grad / max(length(grad), 0.5);
        c.nearness = c.open * (1 - smoothstep(0.35 * shoreRange, shoreRange, c.d));
    }

    return c;
}

// Phase of the waves that run in toward the coast, d being the distance to it
float shorePhase(float d, float warp)
{
    float k = 6.2831853 / shoreWaveLength;
    return -k * d - sqrt(690 * k) * swellSpeed * time + 0.35 * warp;
}

// Phase used by everything that happens at the waterline
float edgePhase(float2 xy, Coast c, float warp)
{
    return c.nearness > 0.5 ? shorePhase(c.d, warp) : swellPhase(xy, warp);
}

// Open sea swell blending into shore waves. ahead moves the sample along the direction of travel.
void addSeaWaves(float2 xy, Coast c, float warp, float ahead, inout float h, inout float2 slope)
{
    float openH = 0;
    float2 openSlope = 0;
    addLongSwell(xy + ahead * swellDir, warp, openH, openSlope);

    float s, co;
    sincos(shorePhase(c.d - ahead, warp), s, co);
    float b = saturate(0.5 + 0.5 * s);
    float shoreH = 0.75 * (2 * pow(b, crestSharpness) - 0.65);
    float2 shoreSlope = c.dir * (0.75 * 0.08 * pow(b, 0.6) * co);

    float size = lerp(inlandWaves, 1, c.open);
    h += size * lerp(openH, shoreH, c.nearness);
    slope += size * lerp(openSlope, shoreSlope, c.nearness);
}

#ifdef SEWER_WAVES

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
    addSeaWaves(OUT.pos.xy, coast, warp, 0, lift, slope);
    float chopHeight = 0;
    addWave(OUT.pos.xy, float2(0.45, 0.89), 730, 0.04, 2.3 * warp, chopHeight, slope);
    lift += chopHeight * coast.open;

    // Flatten far away, and when the camera is close to the surface so it can't see under
    float dist = length(eyePos.xyz - OUT.pos.xyz);
    float amplitude = min(0.5 * waveHeight * min(waveScale, 1.2) * swellLift, 70);
    float cameraRoom = saturate((abs(eyePos.z - waterLevel) - 8) / max(40, 1.6 * amplitude));
    float fade = saturate(1 - dist/9000) * saturate(dist/200) * cameraRoom;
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
    addSeaWaves(xy, coast, warp, 0, h, longSlope);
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

// Fine grained noise for foam, worked out here as no texture has this detail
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

// Noise at a given feature size, rotated to hide its grid, fading out before it can shimmer
float foamOctave(float2 xy, float size, float2 turn, float pixel)
{
    float2 q = float2(dot(xy, turn), dot(xy, float2(-turn.y, turn.x))) / size;
    return lerp(foamNoise(q), 0.5, saturate(1.5 * pixel / size - 0.5));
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
    float3 through = 0.85 * exp(-(depth / viewCos) / clarity);
    float deepness = saturate(depth / 900);
    float3 deepColor = depthColor * lerp(1, float3(0.72, 0.88, 1.05), depthGrade);
    float3 bedColor = tex2Dproj(sampRefract, newscrpos).rgb * lerp(1, float3(0.9, 1.12, 1.08), depthGrade * (1 - deepness));
    float3 refracted = lerp(deepColor, bedColor, through);

    // Reflection
    float3 reflected = getProjectedReflection(IN.screenposclamp - float4(2.1 * reffactor.x, -abs(reffactor.y), 0, 0));
    reflected = lerp(fog.rgb, reflected, fog.a);

    // Smooth out high frequencies at a distance
    float3 adjustnormal = lerp(float3(0, 0, 0.1), normal, pow(saturate(1.05 * fog.a), 2));
    adjustnormal = lerp(adjustnormal, float3(0, 0, 1.0), (1 + EyeVec.z) * (1 - saturate(1 / (dist / 1000 + 1))));

    // Put the long swell back into distant reflections, which the smoothing above removes
    adjustnormal = normalize(adjustnormal);
    adjustnormal.xy -= 0.6 * longSlope * saturate(dist / 8000);

    // Schlick fresnel
    float fresnel = 0.02 + 0.98 * pow(1 - saturate(dot(-EyeVec, normalize(adjustnormal))), 5);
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

    // Foam grain: clumps, thin webbing between bubbles, and fine speckle
    float pixel = length(fwidth(IN.pos.xy));
    float webbing = 1 - abs(2 * foamOctave(IN.pos.xy - float2(7, -4) * time, 19, float2(0.825, 0.565), pixel) - 1);
    float grain = 0.42 * foamOctave(IN.pos.xy + float2(5, 3) * time, 62, float2(1, 0), pixel)
                + 0.36 * webbing
                + 0.22 * foamOctave(IN.pos.xy + float2(3, -6) * time, 8, float2(0.454, 0.891), pixel);
    float patchy = saturate((noiseAt(float3(IN.pos.xy / 700, 0.05 * time)) - 0.3) / 0.3);


    // Coast foam, only along sea coasts known from the map, so lakes and lone rocks get none
    float foam = 0;
    float beach = coast.open * (1 - smoothstep(300, 900, coast.d)) * step(1, place.z);
    float wash = 1 - smoothstep(2, 14 + 8 * patchy, vdepth);
    float ragged = noiseAt(float3(IN.pos.xy / 520, 0.04 * time)) - 0.5;

    // Swash: the front runs up into the shallows as a wave arrives, then dissolves
    float surge = frac((1.5707963 - edgePhase(IN.pos.xy, coast, warp) - 3 * ragged) / 6.2831853);
    float front = lerp(45, 2, smoothstep(0, 0.35, surge));
    float sheet = smoothstep(front - 2, front + 1, vdepth) * (1 - smoothstep(front + 4, front + 34, vdepth));
    float life = smoothstep(0, 0.06, surge) * pow(1 - saturate(surge / 0.75), 1.5);
    float holes = smoothstep(0.8 * surge, 0.8 * surge + 0.35, grain + 0.1);
    float swash = swashFoam * sheet * life * holes * (1 - smoothstep(breakerDepth, 1.5 * breakerDepth, vdepth));

    foam = (swash + shoreFoam * wash * grain) * beach * smoothstep(0, 1.5, vdepth);

    // Relief that still reads under flat light
    result *= 1 + swellContrast * clamp(swellHeight, -1, 1) * fog.a;

    // The crest line comes straight from the timing of whichever wave is in charge, so it is
    // continuous. Distance behind it is in world units, negative in front.
    bool shoreward = coast.nearness > 0.5;
    float waveLength = shoreward ? shoreWaveLength : swellLength;
    float crestPhase = shoreward ? shorePhase(coast.d, warp) : swellPhase(IN.pos.xy, warp);
    float fromCrest = (frac((1.5707963 - crestPhase) / 6.2831853 + 0.2) - 0.2) * waveLength;

    // Fade out where swell and shore waves cross over, as neither line is true there
    float settled = smoothstep(0.1, 0.6, abs(2 * coast.nearness - 1));

    // Long unbroken stretches, chosen mostly along the crest
    float2 alongCrest = shoreward ? IN.pos.xy / 4000 : float2(dot(IN.pos.xy, swellDir) / 9000, dot(IN.pos.xy, swellSide) / 2600);
    float stretches = smoothstep(0.2, 0.36, noiseAt(float3(alongCrest, 0.008 * time)));

    // A ragged, solid lip that breaks up into bubbly webbing behind the crest
    float edge = fromCrest + 110 * (foamOctave(IN.pos.xy, 150, float2(0.6, 0.8), pixel) - 0.5)
                           + 45 * (foamOctave(IN.pos.xy + 8 * time, 47, float2(0.96, 0.28), pixel) - 0.5);
    float softness = 0.006 * dist;
    float trailWidth = 0.1 * trailLength * lerp(swellLength, shoreWaveLength, coast.nearness) * (1 + 0.5 * patchy) + softness;
    float spread = edge / ((edge < 0 ? 22 : 75) + softness);
    float lip = exp(-spread * spread);
    float fading = exp(-max(edge, 0) / trailWidth) * smoothstep(-10, 50, edge);

    float density = saturate(max(lip, 0.62 * fading * (0.5 + patchy)));
    density *= saturate(swellFoam / 0.6 * stretches * settled * coast.open * smoothstep(3, 50, vdepth));
    float cover = smoothstep(0.9 - density, 1.32 - density, grain) * smoothstep(0.02, 0.2, density);
    float crestAmount = 0.9 * saturate(cover * (0.5 + 0.42 * density) + 0.12 * density) * saturate(swellFoam / 0.6);
    float crestFace = smoothstep(-260, -90, edge) * (1 - smoothstep(-2 * softness - 20, 0, edge));
    crestFace *= stretches * settled * coast.open * smoothstep(3, 50, vdepth);
#ifdef DYNAMIC_RIPPLES
    crestAmount *= saturate(waveHeight / 8);
    crestFace *= saturate(waveHeight / 8);
#endif
    foam += crestAmount;

    // Shade the water just in front of the lip to show the wave's shape
    result *= 1 - 0.3 * faceShadow * crestFace * fog.a;

    // Foam is lit by the scene, so it stays dim at night
    float3 foamColor = fogApply(saturate(0.8 * sunAmb + 0.5 * sunColAdjusted + 0.15 * skyCol), fog);
    foamColor *= 0.86 + 0.22 * foamOctave(IN.pos.xy, 26, float2(-0.416, 0.909), pixel); // uneven thickness
    result = lerp(result, foamColor, saturate(foam) * saturate(1 - (dist - 12000) / 8000) * fog.a);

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
