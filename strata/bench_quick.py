import json,urllib.request,time,threading
K=open('/opt/ai-stack/gateway/api_key.txt').read().strip()
URL="http://127.0.0.1:9100/v1/chat/completions"
def call(txt,mt=400):
    b=json.dumps({"model":"qwen4-35b-a3b","messages":[{"role":"user","content":txt}],"max_tokens":mt,"temperature":0.7}).encode()
    t=time.time(); d=json.load(urllib.request.urlopen(urllib.request.Request(URL,b,{"Content-Type":"application/json","Authorization":"Bearer "+K}),timeout=600)); return d["usage"]["completion_tokens"],time.time()-t
P={"代码":"用Python写一个带类型注解的LRU缓存类，并附带简短测试","中文":"写一篇400字关于春天的短文","英文":"Explain how a hash map works in about 300 words."}
for name,p in P.items():
    r=[call(p) for _ in range(2)]
    print(name,["%d tok %.1fs = %.1f tok/s"%(n,dt,n/dt) for n,dt in r])
res=[]
ts=[threading.Thread(target=lambda p=p:res.append(call(p))) for p in list(P.values())+[P["代码"]]]
t0=time.time(); [x.start() for x in ts]; [x.join() for x in ts]; T=time.time()-t0
print("4并发 总吞吐 %.1f tok/s；各请求 tok/s:"%(sum(n for n,_ in res)/T),[round(n/dt,1) for n,dt in res])
