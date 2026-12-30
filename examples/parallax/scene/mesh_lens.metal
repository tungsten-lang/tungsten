// Cache a material lookup, not a painted fracture texture. Each pixel
// records the actual release tick and three independently timed interfaces.
// Fractional bits encode the distance to each bond in material units.
constant int MAP_SIDE=1024;
kernel void mapCrust(device const Facet *cells,device float4 *map,constant float *control,
                     uint i [[thread_position_in_grid]]){
    if(i>=MAP_SIDE*MAP_SIDE)return;
    float2 p=(float2(i%MAP_SIDE,i/MAP_SIDE)+.5)*(2./MAP_SIDE)-1.;
    map[i]=float4(0.,0.,0.,-1.);
    if(dot(p,p)>1.)return;
    for(int j=0;j<int(control[4]);j++){
        Facet f=cells[j];
        float2 u=f.ab.xy,v=f.ab.zw,w=f.cp.xy;
        if(any(p<min(min(u,v),w)) || any(p>max(max(u,v),w)))continue;
        float3 d=float3(cross2(v-u,p-u),cross2(w-v,p-v),cross2(u-w,p-w));
        if(any(d<0.))continue;
        d/=float3(length(v-u),length(w-v),length(u-w));
        map[i]=float4(f.cut.xyz+min(.99,40.*d),f.key.w);
        return;
    }
}
float2 splitMap(float2 uv,float tick,device const float4 *map){
    int2 c=clamp(int2((uv+1.)*(MAP_SIDE*.5)),int2(0),int2(MAP_SIDE-1));
    float4 t=map[c.x+MAP_SIDE*c.y];
    float3 at=floor(t.xyz);
    float3 width=1.-smoothstep(.045,.39,fract(t.xyz));
    float3 open=select(float3(0.),width,(at>0.)&(at<=tick));
    return float2(t.w!=0.&&t.w<=tick?1.:0.,max(open.x,max(open.y,open.z)));
}

// A distance field for each measured fragment outline. Boundary segments
// use the fragment centroid and equivalent radius, even for disconnected
// holes. Odd/even crossings handle non-convex chunks.
constant int TILE_CHAR=256;
struct Contour {float4 span;float4 info;};
kernel void bakeShapes(device const Contour *shapes,device const float4 *segments,
                        device float *atlas,uint i [[thread_position_in_grid]]){
    int index=i/(TILE_CHAR*TILE_CHAR);
    float4 meta=shapes[index].span;
    float2 p=((float2(i%TILE_CHAR,(i/TILE_CHAR)%TILE_CHAR)+.5)*(2./TILE_CHAR)-1.)*meta.z;
    float dist=1.e8;
    bool inside=false;
    for(int j=0;j<int(meta.y);j++){
        float4 ab=segments[int(meta.x)+j];
        float2 a=ab.xy,d=ab.zw-a;
        float2 u=p-a;
        float2 delta=u-d*saturate(dot(u,d)/dot(d,d));
        dist=min(dist,dot(delta,delta));
        if((a.y>p.y)!=(ab.w>p.y) && u.x<d.x*(u.y/d.y))inside=!inside;
    }
    atlas[i]=(inside?-1.:1.)*sqrt(dist);
}
float outline(float2 p,float reach,device const float *tile){
    float2 q=p*(TILE_CHAR*.5/reach)+float(TILE_CHAR-1)*.5;
    float2 bounded=clamp(q,0.,float(TILE_CHAR)-1.001);
    float2 t=fract(bounded);
    int j=int(bounded.x)+int(bounded.y)*TILE_CHAR;
    return mix(mix(tile[j],tile[j+1],t.x),mix(tile[j+TILE_CHAR],tile[j+TILE_CHAR+1],t.x),t.y)
          +length(q-bounded)*(2.*reach/TILE_CHAR);
}
