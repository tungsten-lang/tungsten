#version 330
in vec2 fragTexCoord;
uniform sampler2D texture0;
uniform vec2 axis;
out vec4 finalColor;
void main() {
    vec2 texel=1./vec2(textureSize(texture0,0));
    vec2 uv=fragTexCoord;
    vec3 c=vec3(0.);
    if (axis==vec2(0.)) {
        for (int i=-1;i<=1;i+=2) for(int j=-1;j<=1;j+=2) {
            vec3 v=min(texture(texture0,uv+vec2(i,j)*texel).rgb,vec3(18.));
            float lum=max(max(v.r,v.g),v.b);
            c+=.25*v*smoothstep(.8,2.5,lum);
        }
    } else {
        vec2 delta=axis*texel;
        float sum=0.;
        for(int i=-8;i<=8;i++) {
            float w=exp(-.042*float(i*i));
            c+=w*texture(texture0,uv+float(i)*delta).rgb;
            sum+=w;
        }
        c/=sum;
    }
    finalColor=vec4(c,1.);
}
