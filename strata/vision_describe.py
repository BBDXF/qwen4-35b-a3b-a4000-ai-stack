import base64,json,urllib.request,time,sys
f=sys.argv[1]
uri="data:image/png;base64,"+base64.b64encode(open(f,'rb').read()).decode()
K=open('/opt/ai-stack/gateway/api_key.txt').read().strip()
body=json.dumps({"model":"qwen4-35b-a3b","max_tokens":1500,"temperature":0,"messages":[{"role":"user","content":[{"type":"image_url","image_url":{"url":uri}},{"type":"text","text":"用中文简要描述这张图片的内容（两三句话）。"}]}]}).encode()
for i in range(2):
    t=time.time(); d=json.load(urllib.request.urlopen(urllib.request.Request("http://127.0.0.1:9100/v1/chat/completions",body,{"Content-Type":"application/json","Authorization":"Bearer "+K}),timeout=300))
    print("run",i,"%.1fs"%(time.time()-t),"prompt",d["usage"]["prompt_tokens"],"|",(d["choices"][0]["message"].get("content") or "")[:260].replace("\n"," "))
