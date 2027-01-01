#if canImport(Metal)
extension MetalViewport {
    static let source = """
        #include <metal_stdlib>
        using namespace metal;

        float weatherHash(float i) {
            float k = i - floor(i/251.0)*251.0;
            float h = (k*41.0+29.0)*k;
            return (h - floor(h/251.0)*251.0)/251.0;
        }

        float weatherNoise(float3 point) {
            float3 base = floor(point);
            float3 a = point-base;
            float3 s = a*a*(3.0-2.0*a);
            float i = base.x+57.0*base.y+113.0*base.z;
            float first = mix(weatherHash(i),weatherHash(i+1.0),s.x);
            float second = mix(weatherHash(i+57.0),weatherHash(i+58.0),s.x);
            float third = mix(weatherHash(i+113.0),weatherHash(i+114.0),s.x);
            float last = mix(weatherHash(i+170.0),weatherHash(i+171.0),s.x);
            return mix(mix(first,second,s.y),mix(third,last,s.y),s.z);
        }

        struct ViewData {
            float4 camera;
            float4 right;
            float4 vertical;
            float4 forward;
            float4 lights[8];
            float4 sunCenter;
            float4 sunRight;
            float4 sunUp;
            float4 sunAxis;
            float4 probe;
        };

        struct Raster {
            float4 position [[position]];
            float3 world;
            float3 normal;
            float3 local;
            float4 paint;
            float4 finish;
            float3 detail;
            float2 layers;
        };

        struct ShadowOutput {
            float4 position [[position]];
        };

        vertex ShadowOutput projectShadow(uint id [[vertex_id]], uint instance [[instance_id]],
            const device float4 *mesh [[buffer(0)]],
            const device float4 *models [[buffer(1)]],
            constant float4 *projection [[buffer(2)]]) {
            uint i = instance*10u;
            float3 p = mesh[2u*id].xyz;
            float3 delta = models[i+3u].xyz + p.x*models[i].xyz + p.y*models[i+1u].xyz
                + p.z*models[i+2u].xyz - projection[0].xyz;
            ShadowOutput result;
            result.position = float4(dot(delta,projection[1].xyz)*projection[1].w,
                dot(delta,projection[2].xyz)*projection[1].w,
                0.5+dot(delta,projection[3].xyz)*projection[3].w, 1.0);
            return result;
        }

        vertex Raster projectModel(uint id [[vertex_id]], uint instance [[instance_id]],
            const device float4 *mesh [[buffer(0)]],
            const device float4 *models [[buffer(1)]],
            constant ViewData& view [[buffer(2)]]) {
            uint i = instance * 10u;
            float3 p = mesh[2u * id].xyz;
            float3 n = mesh[2u * id + 1u].xyz;
            float4 origin = models[i+3u];
            float3 point = origin.xyz + p.x*models[i].xyz + p.y*models[i+1u].xyz + p.z*models[i+2u].xyz;
            float3 normal = n.x*models[i+4u].xyz + n.y*models[i+5u].xyz + n.z*models[i+6u].xyz;
            float3 delta = point - view.camera.xyz;
            float z = dot(delta, view.forward.xyz);
            Raster result;
            result.position = float4(dot(delta, view.right.xyz)*view.right.w,
                dot(delta, view.vertical.xyz)*view.vertical.w, view.forward.w, z);
            result.world = point;
            result.local = p;
            result.normal = normalize(normal);
            result.paint = models[i+7u];
            result.finish = models[i+8u];
            result.layers = models[i+9u].zw;
            result.detail = float3(models[i+9u].xy, origin.w);
            return result;
        }

        float2 panorama(float3 d, float yaw) {
            float angle = atan2(d.x,d.z);
            if (abs(d.x)+abs(d.z)<0.0000001) { angle=0.0; }
            return float2(fract((angle-yaw)*0.159154943+0.5),acos(clamp(d.y,-1.0,1.0))*0.318309886);
        }

        fragment float4 shadeModel(Raster data [[stage_in]], constant ViewData& view [[buffer(0)]],
            const device float4 *finishes [[buffer(1)]], const device float4 *atlas [[buffer(2)]],
            depth2d<float, access::read> sunDepth [[texture(0)]]) {
            float3 n = normalize(data.normal);
            float3 v = normalize(view.camera.xyz-data.world);
            float nv = max(0.0, dot(n,v));
            float3 c = data.paint.xyz;
            float3 p = data.local*data.detail.y;
            float pattern = data.detail.x;
            float metallic = data.paint.w;
            float rough = data.finish.w;
            float grain = sin(18.0*p.x+sin(4.0*p.y+5.0*p.z))*sin(9.0*p.z-2.0*p.x);
            float fleck = sin(121.0*p.x+201.0*p.y)*cos(153.0*p.z-169.0*p.x);
            if (pattern > 0.5 && pattern < 1.5) {
                float ring = sin(93.0*p.z+24.0*p.y+3.0*grain+2.0*sin(3.0*p.x));
                c = c*(0.85+0.12*ring+0.09*grain+0.025*fleck);
            }
            if (pattern > 1.5 && pattern < 2.5) {
                c = c*(0.93+0.07*sin(530.0*(p.x+p.z))*sin(581.0*(p.y-p.z)));
                rough = rough+0.045*fleck;
            }
            if (pattern > 2.5 && pattern < 3.5) {
                float vein = abs(sin(12.0*p.x+6.0*p.z+2.0*grain+0.16*fleck));
                c = c*(0.95-0.38*max(0.0,1.0-vein*7.0)+0.045*grain);
            }
            if (pattern > 3.5 && pattern < 4.5) {
                c = c*(0.89+0.075*fleck+0.05*grain);
                rough = rough+fleck*0.07;
            }
            if (pattern > 4.5 && pattern < 5.5) {
                rough = rough+sin(980.0*(p.z+p.y)+grain*4.0)*0.055;
            }
            if (pattern > 5.5) { c = c*(0.97+0.03*fleck); }
            uint start = uint(data.layers.x+0.5);
            uint count = uint(data.layers.y+0.5);
            for (uint j=0u; j<count; j++) {
                float4 layer = finishes[start+j];
                float t = layer.y;
                if (layer.x == 1.0) {
                    rough = mix(rough,0.16,t);
                    c = c*(1.0-0.08*t);
                }
                if (layer.x == 2.0) {
                    float scratch = t*max(0.0,1.0-40.0*abs(sin(420.0*p.x+31.0*p.z+grain)))*(fleck+1.0)*0.5;
                    rough = rough+scratch*0.4;
                    c = c+float3(scratch*0.15);
                }
                if (layer.x == 3.0) {
                    float dust = max(0.0,n.y)*t*(0.75+0.25*grain);
                    c = mix(c,float3(0.62,0.56,0.46),dust);
                    rough = mix(rough,0.95,dust);
                    metallic = metallic*(1.0-dust);
                }
                if (layer.x == 4.0) {
                    float3 q = p+float3(0.254,0.371,0.089);
                    float noise = 0.55*weatherNoise(q*12.0)+0.27*weatherNoise(q*37.0)+0.18*weatherNoise(q*141.0);
                    float rust = clamp((t+noise-1.0)*17.0,0.0,1.0);
                    float3 oxide = float3(0.39,0.091,0.016)*(0.3+0.95*weatherNoise(q*78.0));
                    c = mix(c,oxide,rust);
                    metallic = metallic*(1.0-rust);
                    rough = mix(rough,0.9,rust);
                }
                if (layer.x == 5.0) {
                    c = c*(1.0-0.24*t);
                    rough = mix(rough,0.065,t);
                }
                if (layer.x == 6.0) {
                    float dirt = t*(0.5+0.35*grain+0.15*fleck);
                    c = c*(1.0-0.72*dirt);
                    rough = mix(rough,0.92,dirt);
                }
            }
            rough = clamp(rough,0.025,1.0);
            c = clamp(c,float3(0.0),float3(1.0));
            float3 spec = mix(float3(0.04), c, metallic);
            float3 diffuse = c*(1.0-metallic);
            float fresnel = pow(1.0-min(1.0,nv),5.0);
            float3 r = reflect(-v,n);
            float horizon = smoothstep(-0.5,0.65,r.y);
            float window = pow(max(0.0,dot(r,normalize(float3(-0.6,0.55,0.65)))),10.0);
            float3 env = mix(float3(0.30,0.21,0.16),float3(0.60,0.74,0.95),horizon) + window*2.2;
            float3 light = data.finish.xyz + diffuse*(0.24+0.09*n.y) +
                env*mix(spec,float3(1.0),fresnel)*(1.0-0.65*rough);
            if (view.probe.z > 0.5) {
                float2 reflection = panorama(r,view.probe.x);
                float t = rough * 3.0;
                int level = min(2,int(t));
                float3 glossy = float3(0.0);
                float3 ambient = float3(0.0);
                // Two adjacent roughness levels and the irradiance at the normal.
                for (int j=0; j<3; j++) {
                    int mip = j == 2 ? 3 : level+j;
                    float2 uv = j == 2 ? panorama(n,view.probe.x) : reflection;
                    int offset = 34944;
                    int width = 16;
                    if (mip == 0) { offset = 0; width = 256; }
                    if (mip == 1) { offset = 32768; width = 64; }
                    if (mip == 2) { offset = 34816; }
                    float x = uv.x*float(width)-0.5;
                    float y = clamp(uv.y*float(width)*0.5-0.5,0.0,float(width/2-1));
                    int first = (int(floor(x))+width)%width;
                    int second = (first+1)%width;
                    int a = offset+int(y)*width;
                    int b = offset+min(int(y)+1,width/2-1)*width;
                    float3 top = mix(atlas[a+first].xyz,atlas[a+second].xyz,fract(x));
                    float3 bottom = mix(atlas[b+first].xyz,atlas[b+second].xyz,fract(x));
                    float3 sampleColor = mix(top,bottom,fract(y));
                    if (j == 0) { glossy = sampleColor; }
                    if (j == 1) { glossy = mix(glossy,sampleColor,t-float(level)); }
                    if (j == 2) { ambient = sampleColor; }
                }
                float3 f = mix(spec,float3(1.0),fresnel);
                light = data.finish.xyz + view.probe.y * (ambient*diffuse*(float3(1.0)-f) + glossy*f);
            }
            for (int k=0; k<4; k++) {
                float4 lamp = view.lights[2*k];
                float4 power = view.lights[2*k+1];
                float3 delta = lamp.xyz-data.world*lamp.w;
                float3 l = normalize(delta);
                float atten = mix(1.0,max(0.001,dot(delta,delta)+power.w*power.w),lamp.w);
                float nl = max(0.0,dot(n,l));
                float3 h = normalize(v+l);
                float nh = min(1.0,max(0.0,dot(n,h)));
                float alpha = max(rough*rough,0.035);
                float a2 = alpha*alpha;
                float denom = nh*nh*(a2-1.0)+1.0;
                float d = a2/(3.141593*denom*denom);
                float g = 0.5/max(0.00001, nl*sqrt(nv*nv*(1.0-a2)+a2) + nv*sqrt(nl*nl*(1.0-a2)+a2));
                float3 f = mix(spec,float3(1.0),pow(1.0-clamp(dot(v,h),0.0,1.0),5.0));
                float visibility = 1.0;
                if (float(k) == view.sunCenter.w && nl > 0.0) {
                    float stepSize = view.sunUp.w;
                    float3 toPoint = data.world - view.sunCenter.xyz + n*stepSize*1.15;
                    float2 uv = float2(dot(toPoint,view.sunRight.xyz),-dot(toPoint,view.sunUp.xyz))
                        *(view.sunRight.w*0.5) + float2(0.5);
                    float receiver = 0.5+(dot(toPoint,view.sunAxis.xyz)+stepSize*0.22)*view.sunAxis.w;
                    float2 texel = uv*1536.0 - float2(0.5);
                    float2 base = floor(texel);
                    float2 weights = texel-base;
                    float total = 0.0;
                    for (int sy=0; sy<2; sy++) {
                        for (int sx=0; sx<2; sx++) {
                            float2 coord = clamp(base+float2(float(sx),float(sy)),float2(0.0),float2(1535.0));
                            float blocker = sunDepth.read(uint2(coord));
                            float wx = mix(1.0-weights.x,weights.x,float(sx));
                            float wy = mix(1.0-weights.y,weights.y,float(sy));
                            total = total+wx*wy*step(blocker,receiver);
                        }
                    }
                    visibility = total;
                }
                light = light+(diffuse*(1.0-f)*0.31831+f*(d*g))*power.xyz*(nl*visibility/atten);
            }
            light = light + float3(0.05,0.45,0.91)*data.detail.z*pow(1.0-min(1.0,nv),3.0);
            float3 mapped = light*(2.51*light+0.03)/(light*(2.43*light+0.59)+0.14);
            return float4(pow(clamp(mapped,float3(0.0),float3(1.0)), float3(0.454545)),1.0);
        }
        """
}
#endif
