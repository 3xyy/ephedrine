# Made-up chats for the walk through the Messages page (run.sh).
import json,os,sys,time,uuid,shutil,datetime
H=sys.argv[1]; shutil.rmtree(H,ignore_errors=True)
now=time.time(); n=[0]
def ts(m): return datetime.datetime.fromtimestamp(now-m*60,datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%S.")+"%03dZ"%(n[0]%1000)
class T:
    def __init__(s,proj,sid,agent=None,cwd=None):
        d=f"{H}/.claude/projects/-Users-me-{proj}"; s.p=f"{d}/{sid}.jsonl" if not agent else f"{d}/{sid}/subagents/agent-{agent}.jsonl"; os.makedirs(os.path.dirname(s.p),exist_ok=True); s.f=open(s.p,"w"); s.cwd=cwd or f"/Users/me/{proj}"; s.last=0
    def w(s,m,**d):
        n[0]+=1; u=str(uuid.UUID(int=n[0]+10**30)); s.f.write(json.dumps({"timestamp":ts(m),"uuid":u,"cwd":s.cwd,**d},ensure_ascii=False,separators=(",",":"))+"\n"); s.f.flush(); s.last=now-m*60; return u
    def you(s,m,t): return s.w(m,type="user",origin={"kind":"human"},message={"role":"user","content":t})
    def say(s,m,t,end=False,**k): return s.w(m,type="assistant",message={"role":"assistant","stop_reason":"end_turn" if end else None,"content":[{"type":"text","text":t}]},**k)
    def use(s,m,name,inp):
        i="tu%d"%n[0]; s.w(m,type="assistant",message={"role":"assistant","content":[{"type":"tool_use","id":i,"name":name,"input":inp}]}); return i
    def got(s,m,i,r,err=False): s.w(m,type="user",toolUseResult=r,message={"role":"user","content":[{"type":"tool_result","tool_use_id":i,"content":"x","is_error":err}]})
    def run(s,m,c,d,out,err=False): s.got(m-.05,s.use(m,"Bash",{"command":c,"description":d}),{"stdout":out,"stderr":""} if not err else "Error: "+out,err)
    def title(s,t): s.w(0,type="ai-title",aiTitle=t)
    def end(s): s.f.close(); os.utime(s.p,(s.last,s.last))
A,W,R,O,D,K=["%08d-0000-4000-8000-000000000000"%i for i in (1,2,3,4,5,6)]
a=T("weather-app",A); a.title("Weekly forecast")
a.you(40,"Add a weekly forecast to the widget"); a.say(35,"Looking at the widget first."); a.run(34,"ls Widget","See the widget's files","Widget.swift\nForecast.swift")
a.use(12,"AskUserQuestion",{"questions":[{"question":"What should I do with the old forecast screen?","header":"Old screen","multiSelect":False,"options":[{"label":"Keep it hidden","description":"for one more release"},{"label":"Delete it","description":"nothing links to it any more"}]}]}); a.end()
w=T("website",W); w.title("Sign-up page")
w.you(1500,"Make a sign-up page"); w.say(1495,"The page is up. I used the same form as the login page.",True)
w.you(60,"Now the footer, <b>and</b> tests <img src=x onerror=\"document.title='owned'\">")
for i in range(30): w.say(58-i*.5,f"Step {i+1}: the footer's column {i+1} is in place, and links are checked.")
for i in range(5): w.run(40-i,f"npm test -- part{i}\necho done",["Run the login tests","Run the footer tests","Lint","Build","Run the page tests"][i],"46 passed, 2 failed" if i==4 else "ok",i==4)
w.say(30,"Sign in once so I can make the preview. Run this yourself:\n\n```bash\ncd ~/website && npx preview-tool login --name \"My <b>site</b>\"\n```\n\nThen say *go on*."); w.run(3,"npm run build","Build the page","built in 3.1s"); 
b=T("website",W,agent="a1"); b.you(20,"Test it"); b.run(19,"npm test","Run all tests","x"); b.got(9,b.use(9,"SubagentHandback",{"message":"**2 of 48 tests fail**, both in the login form.\n\n1. “Remember me” is off after a reload.\n2. The error text is missing when the password is empty."}),"ok"); b.end()
open(b.p[:-6]+".meta.json","w").write('{"description":"tests","agentType":"general-purpose"}'); w.end()
r=T("recipes-api",R); r.title("Faster recipe search")
r.you(90,"Search is slow, fix it"); r.say(85,"The slow part is the name lookup. Adding an index.")
i=r.use(80,"Edit",{"file_path":"/Users/me/recipes-api/src/search.ts"}); r.got(79.9,i,{"filePath":"/Users/me/recipes-api/src/search.ts","structuredPatch":[{"oldStart":10,"newStart":10,"lines":[" const rows = all()","-return rows.filter(match)","+return index.find(name)"," }"]}]})
r.run(75,"npm run bench","Measure it","before 412 ms, after 98 ms")
r.say(24,"Search is about **4 times faster**, and all tests pass.\n\n| Query | Before | After |\n|---|--:|--:|\n| `soup` | 412 ms | 98 ms |\n| `apple pie` | 530 ms | 121 ms |\n\n- [x] Index on the recipe name\n- [ ] Old recipes without a name still sort last\n\n> [!NOTE]\n> The index is built once, at the first start.\n\n"+"\n\n".join(f"Paragraph {k}: "+"more about how the index is filled. "*5 for k in range(12)),True); r.end()
d=T("shop",D); d.title("Shop checkout"); d.you(50,"Get the checkout live"); d.say(45,"Checking what's missing.")
d.say(18,"Two things only you can do:\n\n1. `! shop-cli login --test` opens the browser once\n2. `! sudo shop-cli install`, which asks for your password\n3. `! echo one\u200btwo`, with something in it you can't see\n\nThe tests go on meanwhile."); d.end()
k=T("photos",K); k.title("Photo import"); k.you(30,"Import the photos"); k.say(29.5,"Want me to look at the folder first?"); k.say(28,"Check the folder first: `! ls ~/Pictures/import`"); k.w(27,type="user",message={"role":"user","content":"<bash-input>ls ~/Pictures/import</bash-input>"}); k.w(26.9,type="user",message={"role":"user","content":"<bash-stdout>a &lt;b&gt;.jpg\nc.jpg</bash-stdout><bash-stderr></bash-stderr>"})
k.say(8,"Two photos are there. They'd go to **2026/12**.\n\nWant me to import them?",True); k.end()
o=T("notes",O); o.title("<img src=x onerror=alert(1)> notes"); o.you(7000,"Hi"); o.say(6990,"<script>document.title='owned'</script><img src=x onerror=\"document.title='owned'\"> [x](javascript:alert(1)) [site](https://example.com/a)",True); o.end()

# With "files": one more session, whose files are really there (in <home>/work), except the one that's gone.
# With "shelf" it goes on, and the folder is a git repository.
if {"files","shelf"} & set(sys.argv[2:]):
    import base64
    F="00000007-0000-4000-8000-000000000000"; X=os.path.abspath(H)+"/work"; os.makedirs(X+"/docs"); os.makedirs(X+"/src")
    def put(p,t,mode=0o644): open(f"{X}/{p}","wb").write(t if isinstance(t,bytes) else t.encode()); os.chmod(f"{X}/{p}",mode)
    put("docs/plan.md","---\nowner: me\n---\n# The plan\n\n1. Ship the **first** part\n2. Ask `me` before the second\n\n| Part | Day |\n|---|---|\n| One | Mon |\n\n<img src=x onerror=\"document.title='owned'\"><script>document.title='owned'</script>\n\nThe last line.\n")
    put("src/app.js","\n".join(f"line {i} <b>of</b> the code" for i in range(1,1301))+"\n"); put("docs/closed.md","secret",0); put("run.sh","echo hi",0o755)
    put("chart.png",base64.b64decode("iVBORw0KGgoAAAANSUhEUgAAAAoAAAAKCAYAAACNMs+9AAAAFUlEQVR42mP8z8BQz0AEYBxVSF+FABJADveWkH6oAAAAAElFTkSuQmCC")); put("empty.md","")
    f=T("work",F,cwd=X); f.title("Release notes"); f.you(20,"Write the plan")
    def wrote(m,p,t): f.got(m,f.use(m+.1,"Write",{"file_path":p}),{"type":"create","filePath":p,"content":t,"structuredPatch":[],"originalFile":None})
    def edited(m,p,old,new,at=2): f.got(m,f.use(m+.1,"Edit",{"file_path":p}),{"filePath":p,"structuredPatch":[{"oldStart":at,"newStart":at,"oldLines":1,"newLines":1,"lines":["-"+old,"+"+new]}]})
    wrote(18,X+"/docs/plan.md","# The plan\n"); wrote(17,X+"/docs/gone.md","# Gone\n\nIt said this.\n"); edited(16,X+"/docs/gone.md","It said this.","It said that.",3); edited(15,X+"/src/app.js","line 2","line 2 <b>of</b> the code"); wrote(14.5,X+"/docs/closed.md","# Closed\n\nWritten before.\n")
    f.say(6,f"It's all there:\n\n- The plan is in `docs/plan.md`, and at {X}/docs/plan.md too\n- The code is at `src/app.js:640`, see [the picture](chart.png)\n- `docs/gone.md`, `docs/closed.md`, `./run.sh` and `empty.md`\n- Not a file: `npm test docs/plan.md`, Node.js, main.js, mydocs/plan.mdx.bak, docs/plan.md.bak, docs/plan.mdy\n\n```\ndocs/plan.md\n```",True)
    if "shelf" in sys.argv[2:]:
        import subprocess
        def git(*a): subprocess.run(["git","-C",X,"-c","user.name=x","-c","user.email=x@x","-c","commit.gpgsign=false","-c","init.defaultBranch=main",*a],check=True,stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL,env={**os.environ,"GIT_CONFIG_GLOBAL":"/dev/null"})
        code="const all = load();\n\nfunction find(words) {\n  return all.filter((x) => x.includes(words));\n}\n\nexport { find };\n"
        put("src/search.js",code); put("old.txt","gone soon\n"); put("same.txt","same\n"); os.chmod(X+"/docs/closed.md",0o644); git("init"); git("add","src/search.js","old.txt","same.txt","docs/plan.md"); git("commit","-m","x")
        put("src/search.js",code.replace("x.includes(words)","x.toLowerCase().includes(words)").replace("load();","load();\nconst most = 50;")); os.remove(X+"/old.txt"); put("new page.html","<h1>New</h1>\n<b>not bold</b>\n"); os.chmod(X+"/docs/closed.md",0)
        f.say(5,"The [new page](https://example.com/preview_(1)) is up, and the docs are at https://example.org/docs. The picture is in `/tmp/shot.png`.",True)
        wrote(4.8,"/Users/me/.claude/projects/x/memory/note.md","Remember\n"*2003); f.you(4,"Make the search ignore case")
        def patch(m,p,hunks,**k): f.got(m,f.use(m+.1,"Edit",{"file_path":p}),{"filePath":p,"structuredPatch":[{"oldStart":o,"newStart":n,"oldLines":1,"newLines":1,"lines":l} for o,n,l in hunks]})
        patch(3,X+"/src/search.js",[(3,3,[" function find(words) {","-  return all.filter((x) => x.includes(words));","+  return all.filter((x) => x.toLowerCase().includes(words));"," }"])])
        patch(2.5,X+"/src/search.js",[(1,1,[" const all = load();","+const most = 50;"," "])])
        g=T("work",F,"a7",cwd=X); g.f.write(""); g.you(3.2,"Test it"); g.got(2.8,g.use(2.9,"Write",{"file_path":X+"/test/search.test.js"}),{"type":"create","filePath":X+"/test/search.test.js","content":"test('case', () => {});\n","structuredPatch":[],"originalFile":None}); g.say(2.7,"All fine",True,isSidechain=True); g.end()
        open(g.p[:-6]+".meta.json","w").write(json.dumps({"description":"Test the search"}))
        f.say(2,"The search ignores case now.",True)
    f.end()

# With "plans": a session with a plan that waits. The transcript has it as it was before Claude changed it, the file as the session shows it.
if "plans" in sys.argv[2:]:
    G="%08d-0000-4000-8000-000000000000"%8; os.makedirs(H+"/.claude/plans",exist_ok=True); P=H+"/.claude/plans/dark.md"
    p=T("palette",G); p.title("Dark mode"); p.you(30,"Plan a dark mode")
    def plan(m,t): return p.use(m,"ExitPlanMode",{"plan":t,"planFilePath":P})
    p.got(26,plan(27,"# Dark mode\n\n1. Everything at once"),"Error: The user doesn't want to proceed with this tool use.",True); p.you(25,"In small steps, please")
    p.got(20,plan(21,"# Colours first\n\n1. Name them"),{"plan":"# Colours first\n\n1. Name the colours\n","isAgent":False,"filePath":P}); p.you(6,"Now the rest")
    plan(4,"# Dark mode\n\n1. Follow the system\n"); open(P,"w").write("# Dark mode, step by step\n\n1. Follow the system\n2. A switch in the settings\n3. Look at **every** page\n\n| Page | Work |\n|---|---|\n| Start | small |\n| Charts | large |\n"); p.end()
    # Two that broke off: one with an error, one at the usage limit.
    for num,name,text in ((10,"Flaky import","API Error: Connection lost mid-response. The response above may be incomplete."),(11,"At the limit","You've hit your session limit \u00b7 resets 3am (Europe/Berlin)")):
        e=T("broken","%08d-0000-4000-8000-000000000000"%num); e.title(name); e.you(3,"Import it"); e.say(2,text,isApiErrorMessage=True); e.end()
    # A plan that says its file is somewhere else: that one isn't read.
    open(H+"/private.md","w").write("# Not yours to read\n"); q=T("elsewhere","%08d-0000-4000-8000-000000000000"%9); q.title("Elsewhere"); q.you(9,"Plan it")
    q.use(8,"ExitPlanMode",{"plan":"# As the chat has it","planFilePath":H+"/private.md"}); q.end()
