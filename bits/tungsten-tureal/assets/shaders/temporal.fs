#version 330
in vec2 fragTexCoord;
uniform sampler2D texture0,cameraDepth,history;
uniform sampler2D velocity,opaqueColor,sceneColor;
uniform int motionMode,useReactive;
uniform int reconstruct,showHistory;
uniform vec2 jitter;
uniform mat4 invVP,lastVP;
uniform vec4 eyeZ,lastZ;
uniform float feedback;
out vec4 finalColor;

// Compress bright outliers before constructing a luma/chroma box.
vec3 encode(vec3 c) {
    float y=dot(c,vec3(.25,.5,.25));
    return vec3(y,.5*(c.r-c.b),c.g-y)/(1.+y);
}
vec3 decode(vec3 s) {
    return max(vec3(0.),vec3(s.x+s.y-s.z,s.x+s.z,s.x-s.y-s.z)/max(.0001,1.-s.x));
}
#ifdef TU_UPSCALE
// Five bilinear taps approximate a separable Catmull-Rom filter. The
// central pair shares one sample per axis. Drop the four small corner
// products and normalize the remainder to preserve constant radiance.
vec3 centerColor(vec2 at,vec2 dim) {
    vec2 q=at*dim-.5, f=fract(q), p=floor(q)+.5;
    vec2 a=-.5*f*(1.-f)*(1.-f);
    vec2 d=-.5*f*f*(1.-f);
    vec2 c=f*(.5+f*(2.-1.5*f));
    vec2 m=1.-a-d, t=1./dim, center=(p+c/m)*t;
    vec3 mid=textureLod(texture0,center,0.).rgb;
    vec3 row=a.x*textureLod(texture0,vec2((p.x-1.)*t.x,center.y),0.).rgb
            +d.x*textureLod(texture0,vec2((p.x+2.)*t.x,center.y),0.).rgb;
    vec3 col=a.y*textureLod(texture0,vec2(center.x,(p.y-1.)*t.y),0.).rgb
            +d.y*textureLod(texture0,vec2(center.x,(p.y+2.)*t.y),0.).rgb;
    vec3 color=(m.x*m.y*mid+m.y*row+m.x*col)/(1.-(a.x+d.x)*(a.y+d.y));
    // Limit undershoot on the dark side of an HDR emitter.
    return max(.60*mid,color);
}
#endif
// Early exits reject the previous frame entirely. The inspector replays
// this calculation on demand so the history alpha stays available for depth.
float historyWeight=0.;
void includeColor(vec3 color,inout vec3 lo,inout vec3 hi,inout vec3 mean,inout vec3 square) {
    vec3 c=encode(color);
    lo=min(lo,c);
    hi=max(hi,c);
    mean+=c;
    square+=c*c;
}
void resolveFrame() {
    vec2 uv=fragTexCoord;
    bool weighted=reconstruct>=3;
    bool fixedView=reconstruct==4;
    ivec2 size=textureSize(texture0,0), p=ivec2(gl_FragCoord.xy);
#ifdef TU_UPSCALE
    vec2 display=vec2(textureSize(history,0));
    vec2 raster=(uv+.5*jitter)*vec2(size);
    p=clamp(ivec2(floor(raster)),ivec2(0),size-1);
#else
    vec2 display=vec2(size);
#endif
    vec3 current=texelFetch(texture0,p,0).rgb;
    if(motionMode<0) {
        if(feedback>0.) current=mix(current,texelFetch(history,p,0).rgb,feedback);
        finalColor=vec4(current,1.);
        return;
    }
    float depth=texelFetch(cameraDepth,p,0).r;
    // Derive camera motion on the stable pixel lattice. Jitter belongs
    // to the current radiance sample, never to the history coordinates.
    vec4 point=invVP*vec4(vec3(uv,depth)*2.-1.,1.);
    point/=point.w;
    finalColor=vec4(current,dot(eyeZ,point));
#ifdef TU_UPSCALE
    vec3 filtered=centerColor(uv+.5*jitter,vec2(size));
    finalColor.rgb=filtered;
#endif
    float reactive=0.;
    if(useReactive!=0) {
        vec3 base=texelFetch(opaqueColor,p,0).rgb;
        vec3 composite=texelFetch(sceneColor,p,0).rgb;
        reactive=smoothstep(.012,.16,length(encode(composite)-encode(base)));
        // A strongly blended pixel has no single surface depth. Mark it
        // invalid so newly uncovered background also starts afresh.
        if(reactive>.45) finalColor.a=-1.;
    }
    if(motionMode==3) {
        finalColor.rgb=mix(.045*current,vec3(2.,.52,.06),reactive);
        return;
    }
    vec4 flow=motionMode==0 ? vec4(0.) : texelFetch(velocity,p,0);
    if(motionMode==2) {
        vec2 v=-flow.xy*display;
        float angle=length(v)>.001 ? atan(v.y,v.x):0.;
        vec3 ink=.54+.46*cos(angle+vec3(0.,2.094,4.189));
        finalColor.rgb=mix(vec3(.004,.01,.02)+current*.048,ink*1.35,
                           flow.w*smoothstep(.01,1.5,length(v)));
        return;
    }
    if(feedback<=0.) return;
    // Geometry was shifted by jitter in clip space. Where no history
    // survives, reconstruct the center on the stable output lattice.
    vec4 old=fixedView ? vec4(2.*uv-1.,0.,1.) : lastVP*point;
    float edgeMotion=0.;
    if(reconstruct!=0) {
        vec2 offset=.5*jitter;
#ifndef TU_UPSCALE
        finalColor.rgb=texture(texture0,uv+offset).rgb;
#endif
        if(motionMode>0) {
            vec4 nearby=texture(velocity,uv+offset);
            vec2 difference=nearby.xy-flow.xy;
            if(weighted) {
                // Unwritten velocity pixels still move with the camera.
                if(!fixedView && old.w>0.) difference+=(flow.w-nearby.w)*(.5+.5*old.xy/old.w-uv);
            }
            edgeMotion=smoothstep(.05,.6,length(difference*display));
            if(edgeMotion>.45 && !weighted) finalColor.a=-1.;
        }
        // The stable pixel center can straddle fast geometry or an
        // emitter even when the jittered sample itself lies outside.
        if(useReactive!=0) {
            vec3 base=texture(opaqueColor,uv+offset).rgb;
            vec3 composite=texture(sceneColor,uv+offset).rgb;
            reactive=max(reactive,smoothstep(.012,.16,length(encode(composite)-encode(base))));
            if(reactive>.45) finalColor.a=-1.;
        }
    }
    if(flow.w<.5 && old.w<=0.) return;
    bool aligned=fixedView && flow.w<.5;
    vec2 prev=aligned ? uv : (flow.w>.5 ? uv+flow.xy : .5+.5*old.xy/old.w);
    vec2 halfPixel=.5/display;
    if(any(lessThan(prev,halfPixel)) || any(greaterThan(prev,1.-halfPixel))) return;
    vec4 sampleLast=weighted ? vec4(0.) : texture(history,prev);
    float expected=flow.w>.5 ? flow.z : dot(lastZ,point);
    // Bilinear depth can fall between unrelated surfaces. Recover
    // history from this surface, with a gradual falloff as depth error
    // approaches the rejection threshold. Negative depths mark blends.
    float tolerance=max(.025,.012*abs(expected));
    float support=1.;
    float error=abs(sampleLast.a-expected);
#ifdef TU_UPSCALE
    const bool selective=false;
#else
    bool selective=reconstruct>=2;
    if(!selective && error>tolerance) return;
#endif
    // With an unchanged unjittered camera, a stationary point lands
    // exactly on its old pixel. No inverse projection round trip, and
    // only one texel has nonzero weight in the bilinear footprint.
    if(aligned) {
        sampleLast=texelFetch(history,p,0);
        float dz=abs(sampleLast.a-expected);
        if(sampleLast.a<=0. || dz>tolerance) return;
        float reliable=1.-smoothstep(.5*tolerance,tolerance,dz);
        if(reliable<.001) return;
        support=smoothstep(0.,.85,reliable);
    } else if(weighted || error>(selective ? .5 : 1.)*tolerance) {
        vec2 at=prev*display-.5, f=fract(at);
        ivec2 origin=ivec2(floor(at));
        vec4 sum=vec4(0.);
        for(int y=0;y<2;y++) for(int x=0;x<2;x++) {
            ivec2 q=clamp(origin+ivec2(x,y),ivec2(0),ivec2(display)-1);
            vec4 tap=texelFetch(history,q,0);
            vec2 w=mix(1.-f,f,vec2(x,y));
            float dz=abs(tap.a-expected);
            if(tap.a>0. && dz<=tolerance) {
                float reliable=selective ? 1.-smoothstep(.5*tolerance,tolerance,dz) : 1.;
                sum+=vec4(tap.rgb,1.)*(w.x*w.y*reliable);
            }
        }
        if(sum.w<(selective ? .001 : .25)) return;
        sampleLast.rgb=sum.rgb/sum.w;
        support=selective ? smoothstep(0.,.85,sum.w) : sqrt(sum.w);
    }
    vec3 lo=vec3(1.),hi=vec3(-1.),mean=vec3(0.),square=vec3(0.);
    if(weighted) {
        // Reuse the center and clamp each axis once at viewport edges.
        ivec2 a=max(p-1,ivec2(0)), b=min(p+1,size-1);
        includeColor(texelFetch(texture0,ivec2(a.x,p.y),0).rgb,lo,hi,mean,square);
        includeColor(texelFetch(texture0,ivec2(p.x,a.y),0).rgb,lo,hi,mean,square);
        includeColor(current,lo,hi,mean,square);
        includeColor(texelFetch(texture0,ivec2(p.x,b.y),0).rgb,lo,hi,mean,square);
        includeColor(texelFetch(texture0,ivec2(b.x,p.y),0).rgb,lo,hi,mean,square);
    } else {
        for(int i=-1;i<=1;i++) for(int j=-1;j<=1;j++) {
            ivec2 q=clamp(p+ivec2(i,j),ivec2(0),size-1);
            includeColor(texelFetch(texture0,q,0).rgb,lo,hi,mean,square);
        }
    }
    float count=weighted ? 5. : 9.;
    mean/=count;
    vec3 radius=1.55*sqrt(max(vec3(0.),square/count-mean*mean));
    vec3 prior=encode(sampleLast.rgb);
    vec3 bounded=clamp(prior,max(lo,mean-radius),min(hi,mean+radius));
    float motion=length((prev-uv)*display);
    float trust=1.-.78*smoothstep(.035,.29,length(bounded-prior));
    float blend=feedback*trust*mix(1.,.64,smoothstep(.5,22.,motion));
    if(reconstruct!=0) {
        // Bilinear history is most reliable on the pixel lattice.
        // Its variance in each axis is f*(1-f) for fractional offset f.
        vec2 f=fract((prev-uv)*display);
        vec2 variance=f*(1.-f);
        float spread=smoothstep(0.,.12,variance.x+variance.y);
        float moving=max(edgeMotion,max(smoothstep(1.,2.,motion),
                                        spread*smoothstep(.1,2.,motion)));
#ifndef TU_UPSCALE
        // On a stationary surface the exact tap lacks reprojection's
        // small spatial smoothing. Share some of the stable center.
        float center=max(aligned ? .30 : 0.,max(1.-support,max(reactive,moving)));
        current=mix(current,finalColor.rgb,center);
#else
        current=mix(current,finalColor.rgb,max(reactive,moving));
#endif
        blend*=1.-(weighted ? .65 : .55)*moving;
    }
#ifdef TU_UPSCALE
    // A jittered sample near the output center can contribute real
    // subpixel detail. Distant samples contribute through the filter.
    vec2 delta=raster-(vec2(p)+.5);
    float confidence=exp2(-5.*dot(delta,delta));
    current=mix(filtered,current,confidence);
    blend=mix(min(.94,blend+.10),blend,confidence)*support;
#else
    blend*=support;
#endif
    historyWeight=blend*(1.-reactive);
    finalColor.rgb=decode(mix(encode(current),bounded,historyWeight));
}
void main() {
    resolveFrame();
    if(showHistory!=0) {
        float luma=dot(finalColor.rgb,vec3(.2126,.7152,.0722));
        vec3 ink=mix(vec3(1.,.28,.075),vec3(.10,.22,.36),smoothstep(0.,.17,historyWeight));
        ink=mix(ink,vec3(.14,.94,.79),smoothstep(.17,.85,historyWeight));
        finalColor=vec4(ink*(.60+.60*sqrt(clamp(luma,0.,1.))),1.);
    }
}
