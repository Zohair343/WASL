import json,struct,numpy as np
def load(path):
    b=open(path,'rb').read()
    l=struct.unpack('<I',b[12:16])[0]; j=json.loads(b[20:20+l]); binb=b[20+l+8:]
    return j,binb
def accessor(j,binb,a):
    acc=j['accessors'][a]; v=j['bufferViews'][acc['bufferView']]
    ct={5120:np.int8,5121:np.uint8,5122:np.int16,5123:np.uint16,5125:np.uint32,5126:np.float32}[acc['componentType']]
    n={'SCALAR':1,'VEC2':2,'VEC3':3,'VEC4':4,'MAT4':16}[acc['type']]
    off=v.get('byteOffset',0)+acc.get('byteOffset',0)
    stride=v.get('byteStride')
    if stride and stride!=np.dtype(ct).itemsize*n:
        raw=np.frombuffer(binb,dtype=np.uint8,count=stride*acc['count'],offset=off).reshape(acc['count'],stride)
        arr=np.frombuffer(raw[:,:np.dtype(ct).itemsize*n].tobytes(),dtype=ct).reshape(acc['count'],n)
    else:
        arr=np.frombuffer(binb,dtype=ct,count=acc['count']*n,offset=off).reshape(acc['count'],n)
    return arr
def quat_to_mat(q):
    x,y,z,w=q
    return np.array([[1-2*(y*y+z*z),2*(x*y-z*w),2*(x*z+y*w)],[2*(x*y+z*w),1-2*(x*x+z*z),2*(y*z-x*w)],[2*(x*z-y*w),2*(y*z+x*w),1-2*(x*x+y*y)]])
def local_mat(n):
    M=np.eye(4)
    if 'matrix' in n: return np.array(n['matrix']).reshape(4,4).T
    s=np.array(n.get('scale',[1,1,1])); R=quat_to_mat(n.get('rotation',[0,0,0,1]))
    M[:3,:3]=R*s; M[:3,3]=n.get('translation',[0,0,0]); return M
def world_mats(j):
    nodes=j['nodes']; parent={}
    for i,n in enumerate(nodes):
        for c in n.get('children',[]): parent[c]=i
    W={}
    def w(i):
        if i in W: return W[i]
        M=local_mat(nodes[i]); W[i]=(w(parent[i])@M) if i in parent else M; return W[i]
    for i in range(len(nodes)): w(i)
    return W,parent
