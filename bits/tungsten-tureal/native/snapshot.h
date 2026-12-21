// Freeze the triangle stream before its scratch buffer is reused. glTF
// uses little-endian floats and linear vertex colors. The fourth channel
// of a Meridian vertex identifies a shader, not coverage.
V w_tu_draft(V handle) {
    Mesh m=assets(handle)->draft;
    if(!m.vertexCount) return W_NIL;
    const uint16_t little=1;
    if(!*(const uint8_t *)&little) {
        w_raise(w_string("Little-endian host required for GLB capture"));
        return W_NIL;
    }
    BoundingBox b=GetMeshBoundingBox(m);
    V data=w_bytes_new((int64_t)m.vertexCount*9*sizeof(float));
    float *out=(float *)w_as_array(data)->slots;
    for(int i=0;i<m.vertexCount;i++,out+=9) {
        memcpy(out,m.vertices+i*3,3*sizeof(float));
        memcpy(out+3,m.normals+i*3,3*sizeof(float));
        if(!out[3] && !out[4] && !out[5]) out[4]=1;
        for(int k=0;k<3;k++) out[6+k]=powf(m.colors[4*i+k]/255.f,2.2f);
    }
    V info=w_array_new_empty();
    w_array_push(info,data);
    float bounds[]={b.min.x,b.min.y,b.min.z,b.max.x,b.max.y,b.max.z};
    for(int i=0;i<6;i++) w_array_push(info,w_float(bounds[i]));
    return info;
}

static V column_major(Matrix m) {
    float16 values=MatrixToFloatV(m);
    V result=w_array_new_empty();
    for(int j=0;j<16;j++) w_array_push(result,w_float(values.v[j]));
    return result;
}

V w_tu_world(V handle,V group,V k,V x,V y,V z,V scale,V yaw) {
    Matrix parent=transform(x,y,z,scale,yaw);
    if(I(group)<0) return column_major(parent);
    Instances *g=instance_group(assets(handle),group);
    if(I(k)<0 || I(k)>=g->count) {
        w_raise(w_string("Invalid instance"));
        return W_NIL;
    }
    return column_major(instance_world(g,I(k),parent));
}

V w_tu_camera_pose(void) {
    return column_major(MatrixInvert(GetCameraMatrix(camera)));
}
