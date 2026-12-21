#version 330
// Inspect the same 96 x 24 x 96 logical field sampled by the lighting
// solver. Walk voxel boundaries so even an oblique one-cell wall is visible.
in vec2 fragTexCoord;
uniform sampler2D texture0, geometry, radiance;
uniform vec4 lens;     // yaw, elevation, vertical span in cells, aspect
uniform ivec2 mode;    // channel and number of bottom layers to retain
#include "field.glsl"
out vec4 finalColor;

vec3 tint(vec3 linear) {
    return pow(max(linear,vec3(0.)),vec3(1./2.2));
}

vec3 shade(ivec2 t,ivec3 cell,vec3 face,vec3 hit,vec3 color) {
    vec4 shape=texelFetch(geometry,t,0);
    vec3 n=normalize(shape.xyz);
    float exposure=.70+.30*dot(face,vec3(-.54,1.,.36));
    if(mode.x==0) color=tint(color)*exposure;
    if(mode.x==1) color=.5+.5*n;
    if(mode.x==2) {
        vec3 energy=texelFetch(radiance,t,0).rgb;
        color=tint(energy/(.42+energy));
    }
    if(mode.x==3) {
        // Reverse the same capture shear as the radiance pass.
        float h=1.5-abs(shape.w);
        vec3 p=volume.xyz+(vec3(cell)+.5+h*vec3(-sign(shape.w),1.,-1.))*volume.w;
        vec3 indirect=fieldLight(p,n);
        color=tint(indirect/(.065+indirect));
    }
    vec3 edge=abs(hit-vec3(cell)-.5)*(1.-abs(face));
    float seam=smoothstep(.43,.495,max(edge.x,max(edge.y,edge.z)));
    if(mode.y<24 && cell.y==mode.y-1 && face.y>.5)
        return mix(color,vec3(1.,.68,.28),.16+.48*seam);
    return color*(1.-.19*seam);
}

void main() {
    vec2 uv=(fragTexCoord-.5)*vec2(lens.w,-1.);
    vec3 back=vec3(sin(lens.x)*cos(lens.y),sin(lens.y),cos(lens.x)*cos(lens.y));
    vec3 side=vec3(cos(lens.x),0.,-sin(lens.x));
    vec3 up=cross(back,side);
    vec3 eye=vec3(48.,7.,48.)+lens.z*(side*uv.x+up*uv.y)+back*140.;
    vec3 ray=-back;
    for(int i=0;i<3;i++) if(abs(ray[i])<.00001) ray[i]=.00001;
    vec3 inv=1./ray, extent=vec3(96.,float(mode.y),96.);
    vec3 lo=-eye*inv, hi=(extent-eye)*inv;
    vec3 enter=min(lo,hi), leave=max(lo,hi);
    float start=max(enter.x,max(enter.y,enter.z));
    float stop=min(leave.x,min(leave.y,leave.z));
    vec3 backdrop=mix(vec3(.063,.154,.188),vec3(.016,.046,.067),smoothstep(0.,.93,length(uv)));
    vec2 floorPoint=(eye+lo.y*ray).xz-48.;
    vec2 grid=abs(fract(floorPoint/8.+.5)-.5);
    float line=1.-smoothstep(.003,.022,min(grid.x,grid.y));
    float rim=max(abs(floorPoint.x),abs(floorPoint.y));
    backdrop+=vec3(.05,.13,.14)*line*(1.-smoothstep(46.,76.,rim));
    backdrop+=vec3(.22,.49,.47)*(1.-smoothstep(.04,.23,abs(rim-48.)));
    finalColor=vec4(backdrop,1.);
    if(stop<=start) return;
    ivec3 cell=ivec3(clamp(floor(eye+start*ray),vec3(0.),extent-1.));
    ivec3 stride=ivec3(sign(ray));
    vec3 next=(vec3(cell)+step(vec3(0.),ray)-eye)*inv;
    vec3 face=-sign(ray)*step(vec3(start),enter);
    float distance=start;
    for(int i=0;i<216;i++) {
        ivec2 t=cell.xz+96*ivec2(cell.y%6,cell.y/6);
        vec4 diffuse=texelFetch(texture0,t,0);
        if(diffuse.a>.5) {
            finalColor.rgb=shade(t,cell,face,eye+ray*distance,diffuse.rgb);
            return;
        }
        distance=min(next.x,min(next.y,next.z));
        if(distance>=stop) break;
        vec3 axis=step(next,vec3(distance));
        face=-axis*sign(ray);
        cell+=ivec3(axis)*stride;
        if(any(lessThan(cell,ivec3(0))) || any(greaterThanEqual(cell,ivec3(extent)))) break;
        next+=axis*abs(inv);
    }
}
