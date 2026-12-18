# ANSI music: feed PLAY strings to mu_begin/mu_put/mu_commit and run mu_tick against a simulated jiffy clock;
# record the SID writes and check the notes and their times.
import sys, os
from py65.devices.mpu6502 import MPU
root=os.path.join(os.path.dirname(os.path.abspath(__file__)),'..','..','build')+os.sep
sym={}
for l in open(root+'ccgmsterm.sym'):
    p=l.split()
    if len(p)==3: sym[p[2].lstrip('.')]=int(p[1],16)
prg=open(root+'ccgmsterm.prg','rb').read()

def call(m, mem, pc, a=0):
    m.sp=0xfd; mem[0x1ff]=0xff; mem[0x1fe]=0xfe; m.pc=pc; m.a=a
    n=0
    while m.pc!=0xffff:
        m.step(); n+=1; assert n<200000
    
def play(s, pal=1, end_jiffies=6000):
    mem=bytearray(65536); mem[0x0801:0x0801+len(prg)-2]=prg[2:]
    m=MPU(memory=mem)
    mem[sym['is_pal_system']]=pal
    sid=[]            # (jiffy, freq, ctl)
    # SID writes are watched by comparing the registers after every tick
    call(m,mem,sym['mu_begin'])
    for c in s.encode(): call(m,mem,sym['mu_put'],c)
    call(m,mem,sym['mu_commit'])
    last=(0,0); ev=[]; t=0
    while t<end_jiffies:
        mem[0xa2]=t&255; mem[0xa1]=(t>>8)&255
        call(m,mem,sym['mu_tick'])
        cur=(mem[0xd400]|mem[0xd401]<<8, mem[0xd404])
        if cur!=last: ev.append((t,)+cur); last=cur
        if not mem[sym['mu_on']]: break
        t+=1
    return ev, t

ok=True
def check(name, cond, info=''):
    global ok
    ok&=bool(cond); print('OK  ' if cond else 'FAIL', name, info)

# T120 L4: a quarter note is 0.5 s = 30 jiffies; O3 C = 523.25 Hz (as SyncTERM)
ev,t=play("T120L4O3CD")
keys=[e for e in ev if e[2]&1]
check('two notes', len(keys)==2, keys)
if len(keys)==2:
    f=lambda e: e[1]*985248.4/16777216
    check('C5 523.3 Hz', abs(f(keys[0])-523.25)<0.5, f(keys[0]))
    check('D5 587.3 Hz', abs(f(keys[1])-587.33)<0.5, f(keys[1]))
    check('quarter note 30 jiffies', keys[1][0]-keys[0][0]==30, keys[1][0]-keys[0][0])
ev,t=play("T120L4O3C>C<<C")
fs=[e[1] for e in ev if e[2]&1]
check('octaves', len(fs)==3 and abs(fs[1]/fs[0]-2)<0.01 and abs(fs[0]/fs[2]-2)<0.01, fs)
ev,t=play("T240L8O3C.")
d=[e for e in ev if e[2]&1]
ev,t=play("T240L8O3C.P8")
# dotted eighth at T240 = 0.1875 s = 11.25 jiffies; then the end
ev,t=play("T120O3C4P4C4",)
k=[e[0] for e in ev if e[2]&1]
check('rest of a quarter', len(k)==2 and k[1]-k[0]==60, k)
ev,t=play("N37N49")
fs=[e[1] for e in ev if e[2]&1]
check('N37 = C5, N49 = C6', len(fs)==2 and abs(fs[1]/fs[0]-2)<0.01, fs)
ev,t=play("MLT120L4O3CD")
check('legato: no silence between notes', not any(e[2]==0x40 for e in ev[1:-1]), ev)
ev,t=play("t120l4o3c#d-")
fs=[e[1] for e in ev if e[2]&1]
check('lower case, sharp and flat', len(fs)==2 and fs[0]>0 and abs(fs[0]/fs[1]-1)<0.1, fs)
ev,t=play("O3C", pal=0)
check('NTSC clock', abs(ev[0][1]*1022727.3/16777216-523.25)<0.5, ev[0])
ev,t=play("X9Q7 O3C")
check('junk is skipped', len([e for e in ev if e[2]&1])==1)
ev,t=play("O3C"*200+"")
check('overflowing string does not hang', t<6000)
sys.exit(0 if ok else 1)
