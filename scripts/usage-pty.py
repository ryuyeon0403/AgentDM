# 숨은 PTY에서 claude 를 띄워 /usage 화면 글자를 뽑는다(토큰 안 씀). 사용법: usage-pty.py <신뢰된 폴더> <출력 파일>
import os,pty,time,select,sys,re
cwd=sys.argv[1]
pid,fd=pty.fork()
if pid==0:
    os.chdir(cwd); os.environ["TERM"]="xterm-256color"
    for k in list(os.environ):
        if k.startswith("ORCA_") or k.startswith("CLAUDE_CODE_") or k=="CLAUDECODE": os.environ.pop(k,None)
    os.execvp("claude",["claude"])
buf=b""
def pump(t):
    global buf
    end=time.time()+t
    while time.time()<end:
        r,_,_=select.select([fd],[],[],0.3)
        if r:
            try: buf+=os.read(fd,65536)
            except OSError: return
pump(8)
os.write(fd,b"/usage"); pump(1.5); os.write(fd,b"\r"); pump(8)
try:
    os.write(fd,b"\x1b"); pump(1); os.write(fd,b"/exit\r"); pump(2)
except OSError: pass
try: os.kill(pid,9)
except: pass
t=re.sub(rb"\x1b\[[0-9;?]*[ -/]*[@-~]|\x1b\][^\x07]*\x07|\x1b[()][0-9A-B]",b"",buf).decode("utf-8","ignore")
open(sys.argv[2],"w").write(t)
