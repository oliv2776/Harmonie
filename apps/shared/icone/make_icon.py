import sys
from PIL import Image, ImageDraw, ImageFilter
def lerp(a,b,t): return tuple(int(a[i]+(b[i]-a[i])*t) for i in range(3))
def build(c1,c2,out,variant):
    S=2048; img=Image.new("RGBA",(S,S),(0,0,0,0))
    # corps : carré arrondi 1648 px (824 à l'échelle 1024) centré
    m=200; box=(m,m,S-m,S-m); r=370
    grad=Image.new("RGBA",(S,S))
    gp=grad.load()
    for y in range(S):
        for x in range(S):
            t=(x*0.35+y*0.65)/S
            gp[x,y]=lerp(c1,c2,min(1,max(0,t)))+(255,)
    mask=Image.new("L",(S,S),0); ImageDraw.Draw(mask).rounded_rectangle(box,r,fill=255)
    img.paste(grad,(0,0),mask)
    d=ImageDraw.Draw(img)
    # reflet : dégradé blanc très léger sur la moitié haute
    hl=Image.new("RGBA",(S,S),(0,0,0,0)); hp=hl.load()
    for y in range(m,S//2):
        al=int(46*(1-(y-m)/(S//2-m)))
        for x in range(m,S-m): hp[x,y]=(255,255,255,al)
    hl=Image.composite(hl,Image.new("RGBA",(S,S),(0,0,0,0)),mask); img=Image.alpha_composite(img,hl); d=ImageDraw.Draw(img)
    # télécommande : ombre puis corps blanc
    cx=S//2; w=520; top=640; bot=1700
    sh=Image.new("RGBA",(S,S),(0,0,0,0)); ImageDraw.Draw(sh).rounded_rectangle((cx-w//2+12,top+28,cx+w//2+12,bot+28),230,fill=(0,0,0,90))
    sh=sh.filter(ImageFilter.GaussianBlur(26)); img=Image.alpha_composite(img,sh); d=ImageDraw.Draw(img)
    d.rounded_rectangle((cx-w//2,top,cx+w//2,bot),230,fill=(250,251,253,255))
    # écran
    d.rounded_rectangle((cx-190,top+110,cx+190,top+330),60,fill=lerp(c1,c2,.5)+(255,))
    d.rounded_rectangle((cx-190,top+110,cx+190,top+330),60,outline=(255,255,255,70),width=6)
    for i,l in enumerate((260,200,140)):   # lignes : liste d'activités
        d.rounded_rectangle((cx-150,top+160+i*52,cx-150+l,top+184+i*52),12,fill=(255,255,255,210))
    # croix directionnelle
    py=top+600; d.ellipse((cx-150,py-150,cx+150,py+150),fill=(232,236,242,255))
    d.ellipse((cx-62,py-62,cx+62,py+62),fill=lerp(c1,c2,.35)+(255,))
    for dx,dy in ((0,-110),(0,110),(-110,0),(110,0)):
        d.ellipse((cx+dx-12,py+dy-12,cx+dx+12,py+dy+12),fill=(150,160,176,255))
    # deux boutons
    for dx in (-110,110):
        d.ellipse((cx+dx-48,bot-210-48,cx+dx+48,bot-210+48),fill=(232,236,242,255))
    # ondes radio, centrées au-dessus de la télécommande
    n=3 if variant=="full" else 2
    for k in range(n):
        rr=200+k*95
        d.arc((cx-rr, top+40-rr, cx+rr, top+40+rr), start=232, end=308, fill=(255,255,255,240-k*50), width=34)
    img=img.resize((1024,1024),Image.LANCZOS)
    img.save(out+".png")
    img.save(out+".icns",sizes=[(16,16),(32,32),(64,64),(128,128),(256,256),(512,512),(1024,1024)])
build((0,196,205),(18,78,170),"native","native")
build((124,77,255),(214,50,140),"full","full")
