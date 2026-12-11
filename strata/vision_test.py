import zlib,struct,base64,json,urllib.request,time
W=H=128
def px(x,y): return {(0,0):(255,0,0),(1,0):(0,200,0),(0,1):(0,0,255),(1,1):(255,220,0)}[(x*2//W,y*2//H)]
raw=b''.join(b'\x00'+b''.join(bytes(px(x,y)) for x in range(W)) for y in range(H))
def ch(t,d): c=struct.pack('>I',len(d))+t+d; return c+struct.pack('>I',zlib.crc32(t+d)&0xffffffff)
png=b'\x89PNG\r\n\x1a\n'+ch(b'IHDR',struct.pack('>IIBBBBB',W,H,8,2,0,0,0))+ch(b'IDAT',zlib.compress(raw))+ch(b'IEND',b'')
uri="data:image/png;base64,"+base64.b64encode(png).decode()
K=open('/opt/ai-stack/gateway/api_key.txt').read().strip()
body=json.dumps({"model":"qwen4-35b-a3b","max_tokens":1500,"temperature":0,"messages":[{"role":"user","content":[
 {"type":"image_url","image_url":{"url":uri}},{"type":"text","text":"这张图分成四个象限，请分别说出左上、右上、左下、右下的颜色。"}]}]}).encode()
for i in range(2):
    t=time.time()
    try:
        d=json.load(urllib.request.urlopen(urllib.request.Request("http://127.0.0.1:9100/v1/chat/completions",body,{"Content-Type":"application/json","Authorization":"Bearer "+K}),timeout=300))
        print("run",i,"%.1fs"%(time.time()-t),d["usage"]["prompt_tokens"],"prompt tok |",(d["choices"][0]["message"].get("content") or "")[:200].replace("\n"," "))
    except Exception as e:
        print("run",i,"ERR",getattr(e,'read',lambda:b'')()[:300] or e)
