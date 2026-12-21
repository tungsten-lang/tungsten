#version 330
uniform sampler2D texture0;
uniform int passIndex;
out vec4 finalColor;

// Inclusive prefix of premultiplied scatter and opacity. First integrate
// horizontally within each block of eight layers. Then prepend all
// completed blocks to the partial block at the requested endpoint.
void main() {
    ivec2 px=ivec2(gl_FragCoord.xy);
    ivec2 tile=textureSize(texture0,0)/8;
    ivec2 block=px/tile;
    ivec2 at=px-block*tile;
    int end=passIndex==1 ? block.x : block.y;
    vec4 sum=texelFetch(texture0,px,0);
    for(int i=1;i<8;i++) {
        if(i>end) break;
        ivec2 prev=passIndex==1 ? ivec2(block.x-i,block.y) : ivec2(7,block.y-i);
        vec4 v=texelFetch(texture0,at+tile*prev,0);
        sum=v+(1.-v.a)*sum;
    }
    finalColor=sum;
}
