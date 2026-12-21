#version 330
in vec3 world,normal;
in vec4 fragColor;
uniform vec2 detail;
uniform vec3 viewPos;
out vec4 finalColor;

void main() {
    vec3 n=normalize(normal), eye=normalize(viewPos-world);
    vec3 base=fragColor.rgb*vec3(.76,.84,.89);
    if(detail.y<1.) base=.56+.42*cos(6.283185*detail.y+vec3(0.,2.094,4.189));
    vec3 key=normalize(vec3(-.55,.72,.46)), rim=normalize(vec3(.48,.25,-.81));
    float ndl=max(0.,dot(key,n));
    float gloss=pow(max(0.,dot(n,normalize(eye+key))),48.);
    vec3 c=base*(.32+.19*n.y+.53*ndl)+.16*gloss;
    c+=vec3(.24,.42,.55)*max(0.,dot(n,rim));
    finalColor=vec4(c,1.);
}
