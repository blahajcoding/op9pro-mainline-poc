#!/usr/bin/env python3
# Manual S3908 bring-up test: TLMM bit-bang i2c + power/reset sequencing.
# gpio20=SDA gpio21=SCL gpio22=RESET(act-low) gpio31=EN_2V8 gpio197=EN_1V8
import mmap, os, struct, time

f = os.open("/dev/mem", os.O_RDWR | os.O_SYNC)
BASE = 0xF100000
m = mmap.mmap(f, 0x1000000, offset=BASE)

def ctl(g):  return g * 0x1000
def io(g):   return g * 0x1000 + 4
def rd(o):   return struct.unpack("<I", m[o:o+4])[0]
def wr(o,v): m[o:o+4] = struct.pack("<I", v)

SDA, SCL, RST, EN28, EN18 = 20, 21, 22, 31, 197

# open-drain helpers: release = input+pullup (0x3), low = output-low
def rel(g):  wr(ctl(g), 0x3)                 # func0 2mA pull-up input
def low(g):  wr(io(g), 0x0); wr(ctl(g), 0x203)
def get(g):  return rd(io(g)) & 1
# push-pull for power/reset pins (8mA)
def out(g,v): wr(io(g), 0x2 if v else 0x0); wr(ctl(g), 0x2C3)

D = 20e-6
def dly(): time.sleep(D)

def i2c_start():
    rel(SDA); rel(SCL); dly()
    low(SDA); dly(); low(SCL); dly()

def i2c_stop():
    low(SDA); dly(); rel(SCL); dly(); rel(SDA); dly()

def i2c_wbit(b):
    (rel if b else low)(SDA); dly()
    rel(SCL); dly()
    # clock stretching tolerance
    for _ in range(100):
        if get(SCL): break
        time.sleep(1e-4)
    low(SCL); dly()

def i2c_rbit():
    rel(SDA); dly(); rel(SCL); dly()
    for _ in range(100):
        if get(SCL): break
        time.sleep(1e-4)
    b = get(SDA)
    low(SCL); dly()
    return b

def i2c_wbyte(x):
    for i in range(8): i2c_wbit((x >> (7-i)) & 1)
    return i2c_rbit() == 0   # ACK = SDA low

def probe(addr):
    i2c_start()
    ack = i2c_wbyte(addr << 1)
    i2c_stop()
    return ack

def recover():
    rel(SDA)
    for _ in range(9):
        low(SCL); dly(); rel(SCL); dly()
    i2c_start(); i2c_stop()

def lines():
    return "SDA=%d SCL=%d" % (get(SDA), get(SCL))

def scan(tag):
    found = [a for a in range(0x08, 0x78) if probe(a)]
    print("%s: lines %s, ACKs: %s" % (tag, lines(), [hex(a) for a in found] or "none"))
    return found

print("initial:", lines(), "rst=%d en28=%d en18=%d" % (get(RST), get(EN28), get(EN18)))

# T1: probe as-is
scan("T1 as-is")

# T2: bus recovery then probe
recover()
print("after recovery:", lines())
scan("T2 post-recovery")

# T3: reset pulse (assert 5ms, release, wait 150ms), then probe
out(RST, 0); time.sleep(0.005); out(RST, 1); time.sleep(0.15)
recover()
scan("T3 post-reset")

# T4: full power cycle with sequencing:
# reset low, power off 300ms, 1v8 on, 5ms, 2v8 on, 15ms, reset high, 200ms
out(RST, 0)
out(EN28, 0); out(EN18, 0); time.sleep(0.3)
out(EN18, 1); time.sleep(0.005)
out(EN28, 1); time.sleep(0.015)
out(RST, 1); time.sleep(0.2)
recover()
scan("T4 power-cycled")

# T5: same but longer post-reset wait (chip fw boot can take a while)
time.sleep(0.5)
scan("T5 +500ms")
