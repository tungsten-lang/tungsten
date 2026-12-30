// The material takes the same parcel tags as prairie.fs.
float hash2(float2 p) {
    float3 q=fract(p.xyx*float3(.1031,.1030,.0973));
    q+=dot(q,q.yzx+33.33);
    return fract((q.x+q.y)*q.z);
}
float wash(float2 p) {
    float2 a=floor(p),t=fract(p);
    t=t*t*(3.-2.*t);
    return mix(mix(hash2(a),hash2(a+float2(1,0)),t.x),
               mix(hash2(a+float2(0,1)),hash2(a+float2(1)),t.x),t.y);
}
float3 mapSurface(Varying in,constant Frame &f,float lit) {
    float2 p=in.world.xz;
    float t=f.view.w;
    float3 n=normalize(in.normal);
    float nl=saturate(dot(n,normalize(f.light.xyz)));
    float cloud=wash(p*.28+float2(t*.036,0));
    float grain=hash2(floor(p*49.))-.5;
    int tag=int(in.color.a*255.+.5);
    float3 c=in.color.rgb;
    if(tag==251) {
        float h=wash(p*.43)*4.+wash(p*1.3)*.44;
        float contour=1.-smoothstep(0.f,.085f,abs(fract(h)-.5));
        c+=.024*grain+.038*contour+.045*(h-2.);
    } else if(tag==252) {
        c*=.86+.21*wash(p*1.9)+.09*wash(p*9.)+.07*grain;
    } else if(tag==253) {
        float2 uv=p*float2(3.,16.);
        float wave=wash(uv-float2(t*1.3,0.)+wash(p*2.+t*.32));
        c=mix(float3(.073,.40,.43),float3(.26,.75,.70),wave);
        c+=float3(.32,.49,.44)*smoothstep(.81f,.92f,wave)+.035*grain;
    }
    float3 ambient=mix(float3(.45,.52,.62),float3(.63,.70,.81),.5+.5*n.y);
    c*=ambient+float3(.63,.54,.34)*nl*lit;
    c*=.94+.10*cloud;
    float2 screen=in.screen.xy/f.extent.zy-.5;
    return mix(c,float3(.078,.177,.187),.38*smoothstep(.25f,.83f,length(screen)));
}
