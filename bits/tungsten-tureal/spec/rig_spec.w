use ../lib/gltf_skin

-> near(a,b)
  raise "Expected [b], got [a]" if (a-b).abs > ~0.00001

rig = Tureal:Rig.new
hip = rig.joint(-1,0,1,0)
elbow = rig.joint(hip,0,1,0)
hand = rig.joint(elbow,0,1,0)
rig.bind
p = Tureal:Pose.new(rig).update
p.palette.each ->(m)
  Tureal:Affine.identity.each_with_index ->(value,j) near(m[j],value)
p.rotate(elbow,~1.57079632679)
p.update
near(p.socket(hand)[1],2)
near(p.socket(hand)[2],1)
near(Tureal:Affine.point(p.palette[hand],0,3,0)[2],1)
m = Tureal:Affine.trs([3,2,1],Tureal:Affine.angles(~0.5,-~0.71,~1.2),[2,3,4])
product = Tureal:Affine.compose(m,Tureal:Affine.inverse(m))
Tureal:Affine.identity.each_with_index ->(v,j) near(product[j],v)
<< "PASS bind pose, two-bone chain, attachment and nonuniform inverse"

clip = Tureal:Clip.new("reach")
clip.track(hip,"translation",[0,2],[[0,1,0],[4,1,0]])
clip.track(elbow,"rotation",[0,2],[[0,0,0,1],[1,0,0,0]])
clip.track(hand,"scale",[0,1,2],[[1,1,1],[2,2,2],[3,3,3]],"STEP")
rig.clips.push(clip)
sample = rig.sample(0,~3.0)
near(sample.socket(hand)[0],2)
near(sample.socket(hand)[2],1)
near(sample.local[hand][2][0],2)
near(rig.sample(0,~2.0).socket(hip)[0],0)
near(rig.sample(0,~2.0,false).socket(hip)[0],4)
near(rig.sample(0,-~0.5).socket(hip)[0],3)
near(Tureal:Pose.new(rig).mix(clip,1,~0.5).update.socket(hand)[2],~0.70710678)
near(Tureal:Affine.mix([0,0,0,1],[0,0,0,-1],~0.5)[3],1)
curve = Tureal:Track.new(0,"translation",[0,2],[[0,0,0],[0,0,0],[2,0,0],[0,0,0],[4,0,0],[0,0,0]],"CUBICSPLINE")
near(curve.at(1)[0],~2.5)
raise "mutated rest" if rig.rest[0][0] != [0,1,0]
<< "PASS quaternion interpolation, step, cubic, loop, clamp and blended clips"

source = Tureal:Gltf.new(__DIR__ + "/../tests/rig.gltf")
loaded = Tureal:GltfSkin.read(source)
pose = loaded.sample(0,1)
near(pose.socket(loaded.joints[0])[0],-2)
near(pose.socket(loaded.joints[0])[1],3)
near(Tureal:Affine.point(pose.palette[0],2,0,0)[0],-2)
source.document["nodes"][2]["children"] = [1]
failed = false
begin
  Tureal:GltfSkin.read(source)
rescue error
  failed = true
raise "Cyclic rig accepted" if !failed
<< "PASS glTF strided keys, joint order, mesh transform and cycle rejection"
