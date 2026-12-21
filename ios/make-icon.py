# 构建时生成 App 图标（局域网桥：亮色渐变+白桥+黄连接点），纯标准库
import zlib, struct, math, os
S=1024
def px(x,y):
    t=y/S
    r,g,b=0,int(180-60*t),int(90+110*t)
    # 桥面
    if 110<=x<=914 and 690<=y<=750: r,g,b=255,255,255
    # 拱（椭圆环上半）
    dx=(x-512)/362; dy=(y-650)/340
    d=dx*dx+dy*dy
    if y<=650 and 0.78<d<1.02: r,g,b=255,255,255
    # 塔柱
    for cx in (300,724):
        if abs(x-cx)<=24 and 520<=y<=750: r,g,b=255,255,255
    # 吊杆
    for hx in range(220,820,100):
        if abs(x-hx)<=7:
            ddx=(hx-512)/362
            if abs(ddx)<1:
                ay=650-340*math.sqrt(1-ddx*ddx)
                if ay<=y<=690: r,g,b=255,255,255
    # 连接点（黄圆白边）
    for cx,cy,cr in [(300,520,52),(724,520,52),(512,390,60)]:
        dist=math.hypot(x-cx,y-cy)
        if dist<=cr: r,g,b=255,213,79
        elif dist<=cr+14: r,g,b=255,255,255
    return bytes((r,g,b))
raw=b''.join(b'\x00'+b''.join(px(x,y) for x in range(S)) for y in range(S))
def chunk(t,data):
    c=struct.pack('>I',len(data))+t+data
    return c+struct.pack('>I',zlib.crc32(t+data)&0xffffffff)
png=b'\x89PNG\r\n\x1a\n'+chunk(b'IHDR',struct.pack('>IIBBBBB',S,S,8,2,0,0,0))+chunk(b'IDAT',zlib.compress(raw,6))+chunk(b'IEND',b'')
out=os.path.join(os.path.dirname(os.path.abspath(__file__)),'LaojiaBridge','Assets.xcassets','AppIcon.appiconset','icon-1024.png')
os.makedirs(os.path.dirname(out),exist_ok=True)
open(out,'wb').write(png)
print('icon written',out,len(png))
