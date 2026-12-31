
// XE Mod Caustics.fx
// Outdoor water caustics. Core mod for MGE XE, G7 fork.
// Improved caustics by vtastek, from Enhanced Water Shader 2.0


//------------------------------------------------------------
// Caustics post-process

// The caustics intensity setting arrives in alphaRef for this pass
static const float causticsSunlightFactor = 1 - pow(1 - sunVis, 2);
static const float causticsStrengthScalar = 0.05 * alphaRef * saturate(0.75 * causticsSunlightFactor + 0.35 * length(fogColFar));

// Wet sand. It takes its wave timing and shore map from XE Mod Water.fx.
static const float wetHeight = 45;        // how far above the water the ground gets wet, 0 disables
static const float wetDarkness = 0.4;     // how much wet ground is darkened
static const float wetGloss = 0.15;       // sky sheen on wet ground at shallow angles

// Lakes, rivers and swamps have finer, slower, weaker caustics that die out sooner
static const float inlandCaustics = 0.5;  // strength compared with the sea

// How high the ground is wet: jumps up as a wave arrives, then drains slowly
float wetReach(float2 xy, Coast coast)
{
    float reach = 0;
#ifdef SHORE_WAVES
    float warp = waveWarp(xy);
    float edge = noiseAt(float3(xy / 520, 0.04 * time)) - 0.5;
    float since = frac((swashRate * (1.5707963 - edgePhase(xy, coast, warp)) - 3 * edge) / 6.2831853);
    float level = lerp(1.0, 0.45, since) * smoothstep(0, 0.08, since) + 0.45 * (1 - smoothstep(0, 0.08, since));
    reach = wetHeight * level * (1 + 0.5 * edge) * smoothstep(0.02, 0.3, coast.open); // sea shores only
#endif
    return reach;
}

// Constant for a given compile; kept as in the original shader
float causticsRandom()
{
    return frac(cos(dot(3.141592653589793, float2(23.14069263277926, 2.665144142690225))) * 12345.6789);
}

DeferredOut CausticsVS(float4 pos : POSITION, float2 tex : TEXCOORD0, float2 ndc : TEXCOORD1)
{
    DeferredOut OUT;

    // Fix D3D9 half pixel offset
    OUT.pos = float4(ndc.x - rcpRes.x, ndc.y + rcpRes.y, 0, 1);
    OUT.tex = float4(tex, 0, 0);

    // World space reconstruction vector
#ifdef USE_RANGE_FOG
    ndc -= proj[2].xy;
#endif
    OUT.eye = float3(view[0][2], view[1][2], view[2][2]);
    OUT.eye += (ndc.x / proj[0][0]) * float3(view[0][0], view[1][0], view[2][0]);
    OUT.eye += (ndc.y / proj[1][1]) * float3(view[0][1], view[1][1], view[2][1]);
    return OUT;
}

float4 CausticsPS(DeferredOut IN) : COLOR0
{
    float3 c = tex2Dlod(sampBaseTex, IN.tex).rgb;
    float depth = tex2Dlod(sampDepthPoint, IN.tex).r;
    float distanceScale = mgeBlendDistanceScale(IN.eye);
    float fog = fogMWScalar(depth * distanceScale);
    float rand = 0.1 + causticsRandom();

    clip(nearViewRange / distanceScale - depth);

    float3 uwpos = eyePos + IN.eye * depth;
    uwpos.z -= world[3][2] - 2;

    float3 ddpx = ddx(uwpos - eyePos);
    float3 ddpy = ddy(uwpos - eyePos);
    float3 normal = normalize(cross(ddpx, ddpy));

    float fresnel = pow(saturate(1.0 - dot(normal, IN.eye)), 5);

    // uwpos.z is offset by 2, so this is the real height above the water
    float height = uwpos.z - 2;
    clip(max(wetHeight * 1.5 - height, -uwpos.z));

    float3 sunray = uwpos - sunVec * (uwpos.z / sunVec.z);
    Coast coast = readCoast(uwpos.xy, shorePlace());
    float inland = 1 - coast.open;
    float seaPattern = tex3D(sampWater3d, float3(sunray.xy / 1104, rand * time)).b;
    float inlandPattern = tex3D(sampWater3d, float3(sunray.xy / 640, 0.6 * rand * time)).b;
    float caust = causticsStrengthScalar * 5 * lerp(seaPattern, inlandPattern, inland);
    caust *= saturate(125 / depth * min(fwidth(sunray.x), fwidth(sunray.y)));

    // The scene is already fogged, so only brighten or darken what shows through the fog
    float3 surface = max(c - (1 - fog) * fogColNear, 0);
    c += surface * (caust - rand) * saturate(exp(uwpos.z / lerp(400, 170, inland))) * saturate(uwpos.z / -30)
        * lerp(1, inlandCaustics, inland) * fog;

    // Darken the ground just above the water, with a faint sheen
    float reach = wetReach(uwpos.xy, coast);
    float wet = (1 - smoothstep(0.6 * reach, reach + 0.01, height)) * smoothstep(-4, 0, height);
    wet *= saturate(reach / 10); // no wet line at all where no waves wash up
    // Fades out quickly with distance and in thick fog, where it would read as a black outline
    wet *= fog * fog * fog * fog * (1 - smoothstep(2000, 5000, depth * distanceScale));
    float grazing = 1 - saturate(dot(normalize(IN.eye), normal));
    c -= surface * wetDarkness * wet;
    c += skyCol * wetGloss * pow(grazing, 4) * wet;

    if(fresnel > 0.9)
        discard;

    return float4(c, 1);
}
