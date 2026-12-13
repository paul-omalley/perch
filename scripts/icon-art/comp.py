from PIL import Image
import sys
def comp(bg, out, layers=("beans","plastic","stamp","gloss")):
    im=Image.new("RGBA",(1024,1024),bg)
    for n in layers: im.alpha_composite(Image.open(n+".png").convert("RGBA"))
    im.save(out)
comp((244,241,236,255),"prev-light.png"); comp((27,31,36,255),"prev-dark.png")
a=Image.open("prev-light.png"); b=Image.open("prev-dark.png")
s=Image.new("RGB",(1536,768)); s.paste(a.resize((768,768),Image.LANCZOS).convert("RGB"),(0,0)); s.paste(b.resize((768,768),Image.LANCZOS).convert("RGB"),(768,0)); s.save("prev-both.png")
