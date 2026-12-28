extension MetalViewport {
    static let source = """
        #include <metal_stdlib>
        using namespace metal;

        struct ViewData {
            float4 camera;
            float4 right;
            float4 vertical;
            float4 forward;
            float4 lights[8];
        };

        struct Raster {
            float4 position [[position]];
            float3 world;
            float3 normal;
            float3 local;
            float4 paint;
            float4 finish;
            float3 detail;
        };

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
                dot(delta, view.vertical.xyz)*view.vertical.w, z-view.forward.w, z);
            result.world = point;
            result.local = p;
            result.normal = normalize(normal);
            result.paint = models[i+7u];
            result.finish = models[i+8u];
            result.detail = float3(models[i+9u].xy, origin.w);
            return result;
        }

        fragment float4 shadeModel(Raster data [[stage_in]], constant ViewData& view [[buffer(0)]]) {
            float3 n = normalize(data.normal);
            float3 v = normalize(view.camera.xyz-data.world);
            float nv = max(0.0, dot(n,v));
            float3 c = data.paint.xyz;
            float3 p = data.local*data.detail.y;
            float pattern = data.detail.x;
            if (pattern > 0.5 && pattern < 1.5) {
                float r = length(float2(p.z+0.2,p.y+0.1)) + 0.009*sin(p.x*11.0+sin(p.z*15.0));
                c = c * (0.93+0.09*sin(210.0*r)+0.04*sin(530.0*r));
            }
            if (pattern > 1.5 && pattern < 2.5) {
                c = c * (0.95+0.045*sin((p.x+p.z)*450.0)*sin((p.y+p.z)*510.0));
            }
            if (pattern > 2.5 && pattern < 3.5) {
                float vein = sin(17.0*p.x+8.0*p.z+sin(21.0*p.z+sin(p.x*17.0)));
                c = c * (1.0-0.24*pow(max(0.0,vein),40.0));
            }
            float metallic = data.paint.w;
            float rough = max(0.08,data.finish.w);
            float3 spec = mix(float3(0.04), c, metallic);
            float3 diffuse = c*(1.0-metallic);
            float fresnel = pow(1.0-min(1.0,nv),5.0);
            float3 r = reflect(-v,n);
            float horizon = smoothstep(-0.5,0.65,r.y);
            float window = pow(max(0.0,dot(r,normalize(float3(-0.6,0.55,0.65)))),10.0);
            float3 env = mix(float3(0.30,0.21,0.16),float3(0.60,0.74,0.95),horizon) + window*2.2;
            float3 light = data.finish.xyz + diffuse*(0.24+0.09*n.y) +
                env*mix(spec,float3(1.0),fresnel)*(1.0-0.65*rough);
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
                light = light+(diffuse*(1.0-f)*0.31831+f*(d*g))*power.xyz*(nl/atten);
            }
            light = light + float3(0.05,0.45,0.91)*data.detail.z*pow(1.0-min(1.0,nv),3.0);
            float3 mapped = light*(2.51*light+0.03)/(light*(2.43*light+0.59)+0.14);
            return float4(pow(clamp(mapped,float3(0.0),float3(1.0)), float3(0.454545)),1.0);
        }
        """
}
