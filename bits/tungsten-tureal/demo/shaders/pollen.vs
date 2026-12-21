#version 330
in vec3 vertexPosition;
in vec4 vertexColor;
uniform float time;
uniform vec3 viewPos;
uniform mat4 mvp;
out vec2 point;
out float light;
void main() {
    // Each quad has one centre and four corner codes.
    vec2 corners[6]=vec2[6](vec2(-1,-1),vec2(1,-1),vec2(1,1),vec2(1,1),vec2(-1,1),vec2(-1,-1));
    point=corners[gl_VertexID%6];
    float a=vertexColor.b*62.;
    vec3 centre=vertexPosition;
    centre.y=.18+mod(centre.y+time*(.14+.09*sin(a)),13.);
    centre.xz+=.57*vec2(cos(a+time*.46),sin(a+time*.23));
    float dist=length(centre-viewPos);
    light=smoothstep(.85,2.5,dist)*(1.-smoothstep(22.,31.,dist))*(.56+.44*cos(a+time*1.3));
    vec4 p=mvp*vec4(centre,1.);
    p.xy+=point*vec2(.6,1.)*(.021+.012*cos(a*14.));
    gl_Position=p;
}
