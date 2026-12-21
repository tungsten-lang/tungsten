#version 330
in vec3 world;
uniform vec3 viewPos;
uniform sampler2D mirrorMap,texture0;
uniform vec2 resolution;
uniform int mirrored,channelView;
out vec4 finalColor;

void main() {
    vec2 p=world.xz;
    float r=length(p);
    float grain=texture(texture0,p*.38).r;
    vec2 uv=gl_FragCoord.xy/resolution;
    uv.y=1.-uv.y;
    float fade=clamp(1.-normalize(viewPos-world).y,0.,1.);
    vec3 c=vec3(.008,.018,.036)*(.5+grain);
    if(mirrored!=0) {
        vec3 reflection=vec3(0.);
        for(int i=-1;i<=1;i++) for(int j=-1;j<=1;j++)
            reflection+=texture(mirrorMap,uv+(2.+4.*grain)*vec2(i,j)/resolution).rgb;
        c+=reflection*((.05+.42*pow(fade,3.))/9.);
    }
    float line=min(abs(r-1.72),abs(r-1.79));
    float aa=clamp(fwidth(r),.001,.08);
    float brass=1.-smoothstep(.004,.004+aa,line);
    c=mix(c,vec3(.59,.28,.046),brass*.75);
    finalColor=vec4(channelView==2 ? vec3(.5,1.,.5):c,1.);
}
