"""OLIMPO DHI Race Timer – minimal HTTP relay with SQLite journal.
Room secrets are random 128-bit IDs, shared only among the race operators.
No roster or live results is exposed through a public listing.
"""
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
import os, json, sqlite3, threading, time, re, secrets
BASE=Path(__file__).resolve().parent
dbpath=Path(os.environ.get("DHI_DB", str(BASE / "race_data" / "journal.sqlite3")))
dbpath.parent.mkdir(parents=True,exist_ok=True)
DB=sqlite3.connect(dbpath, check_same_thread=False)
DB.execute("PRAGMA journal_mode=WAL")
DB.execute("CREATE TABLE IF NOT EXISTS ops (seq INTEGER PRIMARY KEY AUTOINCREMENT, room TEXT NOT NULL, id TEXT NOT NULL, body TEXT NOT NULL, UNIQUE(room,id))")
DB.execute("CREATE INDEX IF NOT EXISTS roomseq ON ops(room,seq)")
DB.commit()
LOCK=threading.Lock()
EPOCH=secrets.token_hex(12)
PRESENCE={}
HEX=re.compile(r"^[a-f0-9]{32}$")
ID=re.compile(r"^[a-zA-Z0-9:_-]{1,120}$")
KINDS={"rider","event","audit","sequence","order","admission"}
MAX_BODY=4_000_000
def ms():return round(time.time()*1000)
def validop(o):
    return (isinstance(o,dict) and isinstance(o.get("n"),int) and 0<o["n"]<1000000000 
        and isinstance(o.get("id"),str) and ID.fullmatch(o["id"]) 
        and o.get("kind") in KINDS and isinstance(o.get("key"),str) and 0<len(o["key"])<140 
        and "value" in o and len(json.dumps(o,ensure_ascii=False))<250000)
class Handler(BaseHTTPRequestHandler):
    server_version="DHI/5.0"
    def log_message(self,fmt,*args):
        # No room tokens or request bodies in logs.
        pass
    def send(self,status,body,ctype="application/json",cache="no-store"):
        if not isinstance(body,bytes):body=json.dumps(body,ensure_ascii=False,separators=(",",":")).encode()
        self.send_response(status);self.send_header("Content-Type",ctype);self.send_header("Content-Length",str(len(body)))
        self.send_header("Cache-Control",cache);self.send_header("X-Content-Type-Options","nosniff")
        self.send_header("Referrer-Policy","no-referrer");self.send_header("X-Frame-Options","DENY")
        self.end_headers()
        try:self.wfile.write(body)
        except (BrokenPipeError,ConnectionResetError):pass
    def do_GET(self):
        p=self.path.split("?",1)[0]
        if p=="/healthz":return self.send(200,{"ok":True,"version":"5.0"})
        if p in ("/","/index.html"):return self.send(200,(BASE/"index.html").read_bytes(),"text/html; charset=utf-8")
        if p=="/sw.js":return self.send(200,(BASE/"sw.js").read_bytes(),"application/javascript; charset=utf-8")
        if p=="/manifest.webmanifest":return self.send(200,{"name":"DHI Race Timer · OLIMPO","short_name":"DHI Timer","start_url":"/","display":"standalone","background_color":"#fff8f0","theme_color":"#ff6a00"},"application/manifest+json")
        return self.send(404,{"error":"Not found"})
    def do_POST(self):
        if self.path!="/api/sync":return self.send(404,{"error":"Not found"})
        try:
            self.connection.settimeout(12)
            count=int(self.headers.get("Content-Length","0"))
            if not 0<count<=MAX_BODY:return self.send(413,{"error":"Tamaño inválido"})
            obj=json.loads(self.rfile.read(count))
            room=obj.get("race");device=obj.get("device");ops=obj.get("ops",[])
            if not isinstance(room,str) or not HEX.fullmatch(room) or not isinstance(device,str) or not HEX.fullmatch(device):raise ValueError("Código inválido")
            if not isinstance(ops,list) or len(ops)>2000 or not all(validop(o) for o in ops):raise ValueError("Registro inválido")
            cursor=obj.get("cursor",0)
            if not isinstance(cursor,int) or cursor<0:raise ValueError("Cursor inválido")
            with LOCK:
                DB.executemany("INSERT OR IGNORE INTO ops(room,id,body) VALUES(?,?,?)",[(room,o["id"],json.dumps(o,ensure_ascii=False,separators=(",",":"))) for o in ops])
                DB.commit()
                current=DB.execute("SELECT COALESCE(MAX(seq),0) FROM ops WHERE room=?",(room,)).fetchone()[0]
                reset=obj.get("epoch")!=EPOCH or cursor>current
                rows=DB.execute("SELECT seq,body FROM ops WHERE room=? AND seq>? ORDER BY seq",(room,0 if reset else cursor)).fetchall()
                t=ms()
                for key,value in list(PRESENCE.items()):
                    if t-value["seen"]>45000:PRESENCE.pop(key,None)
                role=obj.get("role","")
                stage=obj.get("stage","")
                PRESENCE[(room,device)]={"device":device,"role":role if role in ("start","finish","admin") else "","stage":stage if stage in ("qualy","final") else "", "seen":t,"ready":obj.get("ready") is True}
                peers=[v for (r,d),v in PRESENCE.items() if r==room and d!=device]
            return self.send(200,{"epoch":EPOCH,"cursor":current,"reset":reset,"ops":[json.loads(x[1]) for x in rows],"peers":peers,"serverTime":ms()})
        except (ValueError,TypeError,KeyError,AttributeError,UnicodeError) as e:return self.send(400,{"error":"Solicitud inválida"})
        except (OSError,sqlite3.Error):return self.send(503,{"error":"Servidor temporalmente indisponible"})
if __name__=="__main__":
    port=int(os.environ.get("PORT","8765"))
    print(f"OLIMPO DHI 5.0 | Puerto {port}",flush=True)
    ThreadingHTTPServer((os.environ.get("DHI_BIND","0.0.0.0"),port),Handler).serve_forever()
