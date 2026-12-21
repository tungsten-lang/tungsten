#version 330
// Top-down XZ inspection of the actual higher orders at one world height.
// North is -Z. The graticule stays fixed when the sampling box scrolls.
in vec2 fragTexCoord;
uniform sampler2D texture0,links,green,blue;
uniform int colored;
uniform vec4 region,area;
uniform float layers;
out vec4 finalColor;

void main() {
    if(layers>0.) {
        vec2 p=area.xy+vec2(fragTexCoord.x,-fragTexCoord.y)*area.w;
        vec2 q=(p-region.xy)/region.w;
        ivec2 c=ivec2(floor(q));
        vec3 pass=vec3(1.);
        if(all(greaterThanEqual(c,ivec2(0))) && all(lessThan(c,ivec2(64,32)))) {
            int first=max(0,int(floor((area.z-region.z)/region.w-.5)));
            int end=min(63,int(ceil((area.z+layers-region.z)/region.w-.5)));
            for(int z=first;z<end;z++) {
                ivec2 link=ivec2(c.x+64*(c.y&7),z+64*(c.y>>3));
                ivec2 uv=4*link+ivec2(4.*fract(q));
                float b=texelFetch(texture0,uv,0).b;
                pass*=1.-(colored!=0 ? vec3(b,texelFetch(green,uv,0).b,texelFetch(blue,uv,0).b) : vec3(b));
            }
        }
        vec2 edge=abs(fract(q*4.)-.5);
        float dotMask=1.-smoothstep(.375,.5,max(edge.x,edge.y));
        if(colored!=0) {
            finalColor=vec4(mix(vec3(.018,.034,.073),.85*pass+.017,dotMask),1.);
            return;
        }
        float hit=1.-pass.r;
        vec3 dye=p.x<-19. ? vec3(.39,.89,.96) : vec3(1.,.63,.32);
        finalColor=vec4(mix(vec3(.025,.06,.11),mix(vec3(.065,.15,.205),dye,hit),dotMask),1.);
        return;
    }
    vec3 p=area.xyz+vec3(fragTexCoord.x,0.,fragTexCoord.y)*area.w;
    vec3 q=(p-region.xyz)/region.w;
    vec2 edge=min(q.xz,vec2(64.)-q.xz);
    float boundary=min(edge.x,edge.y);
    vec3 color=vec3(.026,.068,.109);
    if(boundary>=0. && q.y>=0. && q.y<32.) {
        ivec3 c=ivec3(q);
        ivec2 pixel=c.xz+64*ivec2(c.y&7,c.y>>3);
        vec3 light=texelFetch(texture0,pixel,0).rgb;
        color+=.86*(1.-exp(-7.*light));
        vec3 openFace=texelFetch(links,pixel,0).rgb;
        float wall=1.-min(openFace.x,openFace.z);
        color=mix(color,vec3(1.,.91,.74),wall*.9);
    }
    vec2 minor=abs(fract(p.xz/9.+.5)-.5)*9.;
    color+=vec3(.045,.075,.095)*(1.-smoothstep(0.,.36,min(minor.x,minor.y)));
    color=mix(color,vec3(.98,.77,.48),1.-smoothstep(.14,.5,abs(boundary)));
    finalColor=vec4(color,1.);
}
