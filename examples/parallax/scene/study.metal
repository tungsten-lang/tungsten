// The wide instrument shot needs a finder for each micrometre-scale drop.
// Project on the same basis as the optical ray, including the crop. The
// short closing brackets on contact are annotations, separate from the waves.
float3 trackSpray(float3 colour,float2 pixel,device const float *control,device const float4 *marks){
    float ageFrame=control[1];
    float gate=smoothstep(51.,69.,ageFrame)*(1.-smoothstep(180.,206.,ageFrame));
    if(gate==0.)return colour;
    TankLens cam=tankLens(control[0],control[5],float3(control[8],control[9],control[10]));
    float ink=0.,shadow=0.;
    for(int j=0;j<int(control[11]);j++){
        float4 mark=marks[j];
        float3 ray=mark.xyz-cam.eye;
        float d=dot(ray,cam.axis);
        if(d<=.09)continue;
        float2 pos=float2(960.,540.)+float2(1080.,-1080.)*(cam.zoom/d)*float2(dot(ray,cam.right),dot(ray,cam.up));
        float2 delta=abs(pos-pixel);
        if(max(delta.x,delta.y)>30.)continue;
        float z=saturate(mark.w/15.);
        float radius=17.+8.*(1.-smoothstep(51.,85.,ageFrame))-10.*z;
        float edge=abs(length(delta)-radius);
        float arc=smoothstep(.31,.51,min(delta.x,delta.y)/radius);
        float strength=arc*(1.-smoothstep(.18,1.,z));
        ink=max(ink,strength*(1.-smoothstep(.65,1.75,edge)));
        shadow=max(shadow,strength*(1.-smoothstep(1.25,3.6,edge)));
    }
    colour*=1.-.59*gate*shadow;
    return mix(colour,float3(1.,.93,.8),.91*gate*ink);
}
kernel void observe(device uchar4 *film,device const uchar4 *ink,device const float *control,
                    device const float *field,device const float4 *solid,device const Pocket *gas,
                    device const int *tiles,device const int *mist,device const int *waves,
                    device const float4 *marks,uint i [[thread_position_in_grid]]){
    if(i>=2073600)return;
    float last=control[5]<0.?359.:599.;
    uint2 xy=uint2(i%1920,i/1920);
    float3 c=float3(.036,.04,.055);
    if(xy.y>=94 && xy.y<875){
        uint2 pt=xy+uint2(0,56);
        float2 v=(float2(pt)+.5-float2(960.,540.))/float2(1080.,-1080.);
        float3 hdr=blood(v,control[0],control[5],field,solid,gas,tiles,mist,waves,pt,control[7],float3(control[8],control[9],control[10]));
        c=grade(hdr*(1.-.43*dot(v,v)))+(seed(float2(xy)+control[1]*.83)-.5)*.021;
        if(control[5]< -5.5)c=trackSpray(c,float2(pt)+.5,control,marks);
    }else if(xy.y>=875 && xy.y<878){
        c=float(xy.x)<1920.*control[1]/last?float3(1.,.44,.24):float3(.14,.15,.2);
    }
    float4 txt=float4(ink[i])/255.;
    c=c*(1.-txt.w)+txt.xyz;
    c*=smoothstep(0.,9.,control[1])*(1.-smoothstep(last-20.,last,control[1]));
    film[i]=uchar4(uchar3(saturate(c)*255.+.5),255);
}
