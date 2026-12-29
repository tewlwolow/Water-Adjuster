
// XE Mod Caustics.fx
// Outdoor water caustics. Core mod for MGE XE, G7 fork.
// Improved caustics by vtastek, from Enhanced Water Shader 2.0


//------------------------------------------------------------
// Caustics post-process

// The caustics intensity setting arrives in alphaRef for this pass
static const float causticsSunlightFactor = 1 - pow(1 - sunVis, 2);
static const float causticsStrengthScalar = 0.05 * alphaRef * saturate(0.75 * causticsSunlightFactor + 0.35 * length(fogColFar));

// Wet sand. The swell settings must match the ones in XE Mod Water.fx.
static const float wetHeight = 48;        // how far above the water the ground gets wet, 0 disables
static const float wetDarkness = 0.2;     // how much wet ground is darkened
static const float wetGloss = 0.1;       // sky sheen on wet ground at shallow angles
static const float2 wetSwellDir = float2(0.80, 0.60);
static const float wetSwellLength = 5200;
static const float wetSwellSpeed = 0.45;

// How high the ground is wet: jumps up as a swell arrives, then drains slowly
float wetReach(float2 xy)
{
    float k = 6.2831853 / wetSwellLength;
    float warp = 9 * tex3Dlod(sampWater3d, float4(xy / 9000, 0.02 * time, 0)).a;
    float edge = tex3Dlod(sampWater3d, float4(xy / 520, 0.04 * time, 0)).a - 0.5;
    float phase = dot(wetSwellDir, xy) * k - sqrt(690 * k) * wetSwellSpeed * time + 0.2 * warp;
    float since = frac((1.5707963 - phase - 3 * edge) / 6.2831853);
    float level = lerp(1.0, 0.45, since) * smoothstep(0, 0.08, since) + 0.45 * (1 - smoothstep(0, 0.08, since));
    return wetHeight * level * (1 + 0.5 * edge);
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
    float caust = causticsStrengthScalar * 5 * tex3D(sampWater3d, float3(sunray.xy / 1104, rand * time)).b;
    caust *= saturate(125 / depth * min(fwidth(sunray.x), fwidth(sunray.y)));
    c *= 1 + (caust - rand) * saturate(exp(uwpos.z / 400)) * saturate(uwpos.z / -30) * fog;

    // Darken the ground just above the water, with a faint sheen
    float reach = wetReach(uwpos.xy);
    float wet = (1 - smoothstep(0.6 * reach, reach + 0.01, height)) * smoothstep(-4, 0, height) * fog;
    float grazing = 1 - saturate(dot(normalize(IN.eye), normal));
    c *= 1 - wetDarkness * wet;
    c += skyCol * wetGloss * pow(grazing, 4) * wet;

    if(fresnel > 0.9)
        discard;

    return float4(c, 1);
}
