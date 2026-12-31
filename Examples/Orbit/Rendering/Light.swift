import Foundation
import ShakerGeometry

// The scene and its light are authored in Swift. Both Apple Metal and
// Isomer's WebGPU backend compile the same embedded Metal functions.
enum OrbitLight {
    /// Project a hot patch of gas into the disk's horizontal tangent.
    /// The near side slips below the shadow when seen from above. Compress
    /// the foreshortened radius so the shadow still reads from overhead.
    static func eclipseView(from eye: Vector3, angle: Float) -> SIMD4<Float> {
        let view = eye.normalized(or: [0, 0, 1])
        let dip = 1.6 * view.y / (1 + 3 * view.y * view.y).squareRoot()
        // A faster inner orbit. An integer ratio keeps the light continuous
        // when spin wraps or a recorded flight crosses the same tick again.
        let s = sin(5 * angle), c = cos(5 * angle)
        // Fade out at the pole, where the horizontal tangent is undefined.
        let horizontal = max(0.20, (view.x * view.x + view.z * view.z).squareRoot())
        let x = (view.z * s - view.x * c) / horizontal
        let depth = -(view.x * s + view.z * c) / horizontal
        return [dip, x * 1.64, max(0, depth), max(0, -depth)]
    }

    static let source = """
    #include <metal_stdlib>
    using namespace metal;

    struct Frame {
        float4 eye;
        float4 right;
        float4 vertical;
        float4 forward;
        float4 origin;
        float4 axisX;
        float4 axisY;
        float4 axisZ;
        float4 key;
        float4 pilot; // xyz pilot position, w Eclipse rotation in radians
        float4 eclipse;
        float4 sight;
    };
    struct LightPoint {
        float4 position [[position]];
        float3 color;
        float4 ground;
    };

    struct OrbitVertex {
        float4 position [[attribute(0)]];
        float4 normal [[attribute(1)]];
        float4 pigment [[attribute(2)]];
    };

    vertex LightPoint localLight(OrbitVertex vtx [[stage_in]], constant Frame& f [[buffer(1)]]) {
        float3 p = vtx.position.xyz;
        float3 n = vtx.normal.xyz;
        float4 dye = vtx.pigment;
        float3 v = f.origin.xyz + f.axisX.xyz*p.x + f.axisY.xyz*p.y + f.axisZ.xyz*p.z;
        float3 normal = f.axisX.xyz*n.x + f.axisY.xyz*n.y + f.axisZ.xyz*n.z;
        float3 ray = v - f.eye.xyz;
        float z = dot(ray,f.forward.xyz);
        float3 eye = -normalize(ray);
        float3 light = f.key.xyz;
        float lambert = dot(normal,light);
        float soft = smoothstep(-0.65,0.9,lambert);
        float rim = 1.0 - abs(dot(eye,normal));
        float3 shade = mix(float3(0.49,0.52,0.692),float3(1.026,0.988,0.943),soft);
        float3 reflected = dye.xyz*shade + float3(0.016,0.018,0.05)*(1.0-soft);
        float3 color = reflected + float3(0.095,0.12,0.16)*rim*rim*rim*max(0.03,soft);
        float3 local = v - f.origin.xyz;
        float3 pole = normalize(local+float3(0.00001,0.0,0.0));
        float haze = 1.0 - max(0.0, dot(eye,pole));
        float glow = haze*haze;
        float planet = step(0.01,f.origin.w);
        float night = smoothstep(-0.95,0.12,dot(pole,light));
        color *= mix(float3(1.0),mix(float3(0.38,0.52,0.82),float3(1.0),night),planet);
        color += float3(0.068,0.115,0.16)*planet*glow*glow;
        color *= 1.0 - 0.17 * planet;
        color = mix(color,dye.xyz,dye.w);
        float fog = smoothstep(8.0,69.0,length(ray));
        color = mix(color,float3(0.5,0.47,0.79),fog*0.46);
        LightPoint out;
        out.position = float4(dot(ray,f.right.xyz)*f.right.w,dot(ray,f.vertical.xyz)*f.vertical.w,f.forward.w,z);
        out.color = color;
        out.ground = float4(v - f.pilot.xyz, step(0.15,length(f.origin.xyz-f.pilot.xyz)));
        return out;
    }

    fragment float4 coloredLight(LightPoint in [[stage_in]], constant Frame& f [[buffer(0)]]) {
        float3 s = in.ground.xyz;
        // Only the islands carry a ground radius. Keep the suit, signals and
        // animated details opaque. The sight vector ends at the pilot's chest.
        if (f.origin.w > 0.0 && f.sight.w > 0.008) {
            float3 ray = s + (f.pilot.xyz - f.eye.xyz);
            float t = dot(ray,f.sight.xyz)*f.sight.w;
            if (t > 0.0 && t < 1.06) {
                float3 offset = ray - t*f.sight.xyz;
                float h = dot(offset,f.vertical.xyz);
                float d2 = dot(offset,offset)-0.57*h*h;
                float width = 0.066+0.695*t;
                float limit = width*width;
                if (d2 < limit) {
                    float3 local = ray+(f.eye.xyz-f.origin.xyz);
                    float altitude = length(local)-f.origin.w;
                    if (f.axisX.w > 0.0) {
                        // Ember's second floor is cylindrical about local X.
                        float2 wall = float2(dot(local,f.axisY.xyz),dot(local,f.axisZ.xyz));
                        altitude = min(altitude,abs(length(wall)-f.axisX.w));
                    }
                    float mask = smoothstep(0.18,0.40,altitude)*smoothstep(0.008,0.02,f.sight.w);
                    mask *= (1.0-smoothstep(0.91,1.06,t))*(1.0-smoothstep(0.52*limit,limit,d2));
                    // Lock the pattern to pixels so even layered leaves fade
                    // together, without transparent sorting or animated noise.
                    float noise = fract(52.982*fract(dot(floor(in.position.xy),float2(0.06711056,0.00583715))));
                    if (noise < mask) { discard_fragment(); }
                }
            }
        }
        float q = dot(s,f.key.xyz);
        float3 cast = s-f.key.xyz*q;
        float contact = 1.0-smoothstep(0.13,0.54,length(s));
        float soft = (1.0-smoothstep(0.12,0.42,length(cast)))*(1.0-smoothstep(0.53,1.12,-q));
        float shade = max(contact*0.55,soft*0.49)*in.ground.w;
        float3 c = in.color * (1.0 - float3(1.0,0.93,0.72)*shade);
        return float4(c,1.0);
    }

    struct Dome {
        float4 position [[position]];
        float3 direction;
        float4 lens;
        float3 tangent;
    };
    vertex Dome heavens(uint id [[vertex_id]], const device float4 *triangle [[buffer(0)]],
        constant Frame& f [[buffer(1)]]) {
        float2 p = triangle[id].xy;
        Dome out;
        out.position = float4(p.x,p.y,0.0,1.0);
        out.direction = f.forward.xyz + (p.x / f.right.w)*f.right.xyz + (p.y / f.vertical.w)*f.vertical.xyz;
        float3 lens = f.eclipse.xyz - f.eye.xyz;
        float distance = max(0.001,length(lens));
        float3 axis = lens/distance;
        float3 side = cross(float3(0.001,1.0,0.001),axis);
        if (dot(side,side) < 0.00000001) { side = float3(1.0,0.0,0.0); }
        out.lens = float4(axis,f.eclipse.w/distance);
        out.tangent = normalize(side);
        return out;
    }

    float cellHash(float2 p) {
        float3 h = fract(float3(p.x,p.y,p.x)*float3(0.1031,0.1030,0.0973));
        float t = dot(h,h.yzx+33.33);
        return fract((h.x+h.y+t+t)*(h.z+t));
    }
    float pinlights(float2 coord, float scale, float phase) {
        float2 uv = coord * scale;
        float2 ij = floor(uv);
        float h = cellHash(ij);
        float2 star = fract(uv) - (float2(0.14) + float2(h,fract(h*375.23))*0.72);
        float spot = 1.0 - smoothstep(0.0,0.020+0.058*h,length(star));
        return spot * smoothstep(0.76,0.98,fract(h * 313.7)) * (0.7+0.3*sin(phase+h*52.0));
    }

    // The rear of the disk bends over the shadow. A thinner secondary
    // image curls under the same boundary, towards the foreground ribbon.
    float3 accretion(float3 sky, float2 p, float r, float angle, float scale, float4 orbit) {
        float detail = smoothstep(0.112,0.38,scale);
        float approach = smoothstep(0.175,0.57,scale);
        float x = 0.997*p.x + 0.077*p.y;
        float y = 0.997*p.y - 0.077*p.x;
        float r2 = max(r*r,0.91);
        float spread = 1.0/(1.0+0.73*x*x);
        float side = smoothstep(-1.72,1.35,x);
        float3 fire = mix(float3(0.99,0.623,0.137),float3(0.86,0.138,0.101),side);
        float3 amber = float3(0.982,0.467,0.079);
        float3 ivory = float3(1.0,0.964,0.765);
        // Integer harmonics stay continuous as the planet wraps at 2 pi.
        float wave = sin(x*3.6 - angle*7.0);
        float drift = sin(7.2*x + angle*15.0 + wave + 8.1*y);

        // The corona opens up on approach, leaving a crisp dark interior.
        float distance = abs(r-1.0);
        float breath = 1.0 + 0.055*wave + 0.02*drift;
        float halo = 1.0-smoothstep(0.0,(0.65+1.94*approach)*breath,distance);
        float heat = 1.0-smoothstep(0.0,0.46+0.31*approach,distance);
        float lit = halo*halo*(0.31+0.51*approach)*(0.91+0.09*drift);
        float3 corona = mix(float3(0.46,0.21,0.74),amber,heat*heat);
        float3 light = mix(sky,corona+sky*0.45,lit);
        // Stretch the same highlight along the lensed arc on the far
        // side and the winding filaments as it comes around the front.
        float dx = x-orbit.y;
        float falloff = max(0.0,1.0-1.42*dx*dx);
        float flare = falloff*falloff;
        float rearLight = flare*orbit.w;
        float opening = abs(orbit.x)*spread;
        float sail = y*(1.0-1.29/r2)-0.39*opening;
        float echo = y*(1.0-1.093/r2)+0.23*opening;
        float curl = 0.5+detail*0.5*sin(66.0*sail + 2.1*drift - angle*12.0 + 0.62*rearLight);
        float haze = smoothstep(-0.12,0.27,y)*(1.0-smoothstep(0.0,0.45,abs(sail)));
        float rear = haze*(0.54+0.4*curl);
        float3 gas = mix(light,mix(fire,amber,heat*heat),rear);
        gas += float3(0.149,0.089,0.032)*heat*heat*(0.91+0.09*wave);
        gas += float3(0.102,0.33,0.173)*haze*haze*(0.32+0.68*curl);
        gas += float3(0.26,0.40,0.42)*haze*haze*rearLight;
        float lower = (1.0-smoothstep(-0.32,0.05,y))*(1.0-smoothstep(0.0,0.197,abs(echo)));
        gas = mix(gas,float3(0.25,0.71,0.95),lower*(0.71+0.148*drift));
        float3 shade = float3(0.015,0.008,0.054)+float3(0.042,0.019,0.112)*smoothstep(0.78,1.0,r);
        float3 result = mix(shade,gas,smoothstep(0.989,1.025,r));
        float glow = 1.0-smoothstep(0.0,0.168,abs(r-1.02));
        float rim = 1.0-smoothstep(0.0,0.045-0.024*detail,abs(r-1.0));
        result += float3(0.87,0.377,0.092)*glow*glow*(0.698+0.12*drift);
        result = mix(result,ivory,rim);

        // Six winding filaments. Suppress the finest detail at a distance.
        float z = y + orbit.x*spread + 0.026*wave + 0.014*drift;
        float threads = -cos(z*94.248);
        float veil = 1.0-smoothstep(0.0,0.447+0.23*approach,abs(z));
        float core = 1.0-smoothstep(0.106,0.21,abs(z));
        float silk = (0.454+0.441*threads*detail)*(0.90+0.10*drift);
        result = mix(result,fire,veil*veil*0.29);
        result = mix(result,mix(fire,ivory,silk),core*(0.48+0.49*silk));
        result += float3(0.33,0.46,0.39)*core*flare*orbit.z*(0.45+0.55*silk);
        return mix(sky,result,1.0-smoothstep(1.46,3.98,r));
    }

    fragment float4 galaxy(Dome in [[stage_in]], constant Frame& f [[buffer(0)]]) {
        float3 d = normalize(in.direction);
        float t = f.eye.w;
        float3 axis = in.lens.xyz;
        float facing = dot(axis,d);
        float scale = in.lens.w;
        float2 disk = float2(0.0);
        float radius = 0.0;
        float lensing = 0.0;
        // Reject rays outside four apparent radii before projecting into the disk.
        if (1.0-facing < (1.0+facing)*4.0*scale*scale && facing > -0.98) {
            float3 tangent = in.tangent;
            disk = float2(dot(tangent,d),dot(cross(axis,tangent),d)) * (2.0/(scale*(1.0+facing)));
            radius = length(disk);
            // Map each ray back through a thin lens in the same stereographic
            // plane as the ring. The sign change forms the inverted inner image.
            lensing = 1.0-smoothstep(1.55,4.0,radius);
            float magnification = 1.0-2.40*lensing/max(0.84,radius*radius);
            float m = (1.0-facing)*magnification*magnification;
            float3 source = (d-axis*facing)*(2.0*magnification);
            d = ((1.0+facing-m)*axis+source)/(1.0+facing+m);
        }
        float3 night = float3(0.040,0.061,0.16);
        float3 dusk = float3(0.104,0.111,0.33);
        float3 light = float3(0.87,0.432,0.571);
        float s = d.y + 0.13*d.x;
        float3 sky = mix(dusk,night,smoothstep(-0.03,0.55,s));
        sky = mix(sky,light,1.0-smoothstep(-0.69,-0.03,s));
        // One fold in the sky, seen through the same lens as the stars.
        // The blue-green lower edge falls off sharply towards the horizon.
        // Above it the violet crest draws close, then opens away again.
        float ribbon = s-0.105+0.13*sin(d.x*4.75-d.z*1.8);
        float haze = max(0.0,1.0-10.5*ribbon*ribbon);
        float edge = ribbon+0.073;
        float veil = max(0.0,1.0+6.5*edge-11.5*abs(edge));
        float crest = max(0.0,1.0-abs(12.0*(ribbon-0.045)+1.15*d.x*d.z));
        sky += float3(0.109,0.070,0.193)*(haze*haze);
        sky += float3(-0.089,0.174,0.005)*(veil*veil);
        sky += float3(0.146,0.055,0.097)*(crest*crest);
        float2 cell = float2(d.x+d.z*0.47,d.y-d.z*0.46);
        float stars = pinlights(cell,36.0,t);
        float cluster = pinlights(float2(d.x-d.y*0.26,d.z+d.y*0.84),83.0,0.8*t);
        float3 sparks = float3(1.0,0.94,0.78)*stars + float3(0.52,0.8,1.0)*cluster*0.7;
        if (lensing > 0.0) {
            sky = mix(sky,sky*float3(0.23,0.28,0.49)+float3(0.01,0.022,0.07),lensing);
            sky = accretion(sky+sparks,disk,radius,f.pilot.w,scale,f.origin);
        } else {
            sky += sparks;
        }
        float dawn = f.key.w;
        float sun = 1.0-smoothstep(0.0,0.94,length(d-f.key.xyz));
        sky = mix(sky, mix(float3(1.0,0.651,0.485),float3(0.10,0.53,0.84),smoothstep(-0.64,0.68,s)),dawn*0.82);
        sky += float3(1.0,0.69,0.31)*sun*sun*dawn;
        return float4(sky,1.0);
    }
    """
}
