kernel void expose(device uchar4* film [[buffer(0)]],device const uchar4* ink [[buffer(1)]],
                   device const float* c [[buffer(2)]],device const float4* points [[buffer(3)]],
                   device const uchar* digits [[buffer(4)]],device const float* field [[buffer(5)]],
                   device const float4 *solid [[buffer(6)]],device const Pocket *gas [[buffer(7)]],
                   device const int *tiles [[buffer(8)]],device const int *mist [[buffer(9)]],device const int *waves [[buffer(10)]],uint i [[thread_position_in_grid]]) {
    if(i>=2073600) return;
    uint2 xy=uint2(i%1920,i/1920);
    float2 v=(float2(xy)+.5-float2(960.,540.))/float2(1080.,-1080.);
    float t=c[0]; float3 picture;
    if(t<15. || t>=90.) picture=heavens(v,t,c[3]);
    else if(t<20.) picture=seconds(v,t,points);
    else if(t<35.) picture=sculpture(v,t);
    else if(t<50.) picture=blood(v,t,c[5],field,solid,gas,tiles,mist,waves,xy,c[7],float3(0.));
    else if(t<55.) picture=digitRain(v,t,digits);
    else if(t<63.3333 || (t>=75. && t<85.)) picture=harmonics(v,t,c[6]);
    else if(t>=85.) picture=aperture(v*1.40,t);
    else picture=lanes(v,t,c[6]);
    // Exposure dips on the boundaries between sequences. Keep the
    // on-beat cuts within a sequence crisp and leave type on a clean plate.
    float gate=min(min(abs(t-35.),abs(t-75.)),min(abs(t-50.),abs(t-90.)));
    float mask=smoothstep(0.,.27,gate)*smoothstep(0.,.32,abs(t-10.));
    if(c[4]>.5)picture*=1.-.90*smoothstep(44.23,44.94,t);
    if(c[4]<.5 && t>42. && t<45.)picture*=1.-.91*smoothstep(.228,.421,-v.y)*smoothstep(42.,42.55,t);
    if(t>=77. && t<85.)picture*=.14+.86*smoothstep(.09,.25,abs(v.y));
    if(t>=70. && t<75.)picture*=.66;
    if(t>=85. && t<90.)picture*=.62;
    float3 col=grade(picture*(1.-.43*dot(v,v)));
    float4 letters=float4(ink[i])/255.;
    col=col*(1.-letters.w)+letters.xyz;
    float wipe=min(min(abs(t-15.),abs(t-55.)),abs(t-85.));
    float shutter=smoothstep(-.055,.055,(wipe*2.9-.036)-abs(v.y-.16*v.x));
    col*=mix(.0,1.,shutter);
    col+=.12*ice*exp(-290.*abs((wipe*2.9-.036)-abs(v.y-.16*v.x)));
    float grain=(seed(float2(xy)+c[1]*.83)-.5)*.028;
    col=(col+grain)*c[2]*mask;
    if(c[4]>.5)col*=1.-smoothstep(46.25,46.66,t);
    film[i]=uchar4(uchar3(saturate(col)*255.+.5),255);
}
