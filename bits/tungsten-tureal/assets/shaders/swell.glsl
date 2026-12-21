// Wind direction in XZ, dimensionless amplitude and speed. The chart
// stores a single state. The comparison view can keep the left side calm.
uniform vec4 seaWind;
uniform vec3 seaLook; // white water, color index + 1, divider in raster pixels

// Waves travel independently. Sum the analytic slopes before constructing
// the normal. Roll off short waves as their wavelength approaches a pixel.
vec3 swell(vec2 p,float pixel,float clock) {
    vec2 across=vec2(-seaWind.y,seaWind.x);
    vec2 q=vec2(dot(seaWind.xy,p),dot(across,p));
    vec4 k=vec4(2.7,5.4,11.3,24.);
    vec4 phase=k*(q.x*vec4(.98,.79,.94,.57)+q.y*vec4(.20,-.61,-.34,.82))
               -clock*sqrt(9.81*k)+vec4(0.,1.1,2.3,3.8);
    vec4 band=1.-smoothstep(vec4(.55),vec4(2.7),pixel*k);
    vec4 slope=cos(phase)*band*vec4(.17,.13,.10,.06);
    float height=dot(sin(phase)*band,vec4(.52,.27,.14,.07));
    vec2 gradient=seaWind.xy*dot(slope,vec4(.98,.79,.94,.57))
                 +across*dot(slope,vec4(.20,-.61,-.34,.82));
    return vec3(gradient,height)*seaWind.z;
}

vec3 waveColor(vec3 sea,vec3 waves,float shoal,float ripple,float wake,float spray,
               float shade,float night,vec3 sun,vec3 eye,out float froth) {
    vec3 n=normalize(vec3(-waves.x,1.,-waves.y));
    vec3 light=normalize(sun);
    vec3 spec=reflect(-eye,n);
    float grazing=pow(1.-max(0.,dot(eye,n)),4.);
    float daylight=1.-night;
    float lightOnWater=daylight*(1.-shade);
    float crest=waves.z+.15*(ripple-.5);
    float broken=smoothstep(.35,.72,crest+.22*shoal+.38*(spray-.5));
    float bubbles=smoothstep(.18,.82,spray+.32*wake-.12);
    froth=clamp(.74*seaLook.x*broken*bubbles*smoothstep(.32,.74,wake+.23*ripple),0.,1.);
    // Deep and shallow colors are independent of the tide forecasts.
    if(seaLook.y==2.) sea=sea*vec3(.85,1.20,.77)+vec3(.014,.07,.024)*daylight;
    if(seaLook.y==3.) sea=mix(sea,sea.g*vec3(.69,.89,1.12),.72)*.79;
    if(seaLook.y==4.) sea=sea*vec3(1.15,.95,1.16)+vec3(.05,.10,.15)*daylight;
    float side=dot(n.xz,light.xz);
    sea*=1.+.22*waves.z+.66*side;
    sea+=vec3(.22,.46,.62)*grazing*(.15+.85*daylight);
    float gloss=pow(max(0.,dot(spec,light)),96.);
    float glint=pow(max(0.,dot(spec,light)),380.);
    sea+=lightOnWater*vec3(1.,.81,.54)*(.55*gloss+1.6*glint);
    vec3 white=mix(vec3(.80,.96,1.),vec3(.18,.39,.55),night);
    return mix(sea,white,froth*(.62+.29*lightOnWater));
}
