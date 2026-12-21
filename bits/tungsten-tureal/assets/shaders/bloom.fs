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
        // Both blur targets have identical dimensions and linear clamp
        // sampling. One fractional fetch reconstructs two Gaussian taps.
        c=texture(texture0,uv).rgb;
        float sum=1.;
        for(int i=1;i<=7;i+=2) {
            float a=exp(-.042*float(i*i));
            float b=exp(-.042*float((i+1)*(i+1)));
            vec2 offset=delta*(float(i)+b/(a+b));
            c+=(a+b)*(texture(texture0,uv-offset).rgb+texture(texture0,uv+offset).rgb);
            sum+=2.*(a+b);
        }
        c/=sum;
    }
    finalColor=vec4(c,1.);
}
