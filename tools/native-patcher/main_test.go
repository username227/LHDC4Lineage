package main

import (
    "bytes"
    "encoding/binary"
    "testing"
)

// Minimal synthetic ELF: enough structure for parse/placement checks; no ROM bytes.
func fixture() []byte {
    d:=make([]byte,0x3300)
    copy(d,[]byte{127,'E','L','F',2,1,1})
    h16:=func(o int,v uint16){binary.LittleEndian.PutUint16(d[o:],v)}
    h16(16,3);h16(18,183);put32(d,20,1)
    put64(d,32,64);put64(d,40,0x3200)
    h16(52,64);h16(54,56);h16(56,5);h16(58,64);h16(60,2);h16(62,1)
    header:=func(i int, typ, flags uint32, off,va,fs,ms,align int){
        pos:=64+i*56
        put32(d,pos,typ);put32(d,pos+4,flags)
        put64(d,pos+8,off);put64(d,pos+16,va);put64(d,pos+24,va)
        put64(d,pos+32,fs);put64(d,pos+40,ms);put64(d,pos+48,align)
    }
    header(0,6,4,64,64,5*56,5*56,8)
    header(1,1,4,0,0,0x700,0x700,4096)
    header(2,1,5,0x1000,0x1000,0xf80,0xf80,4096)
    header(3,1,6,0x2000,0x2000,0x100,0x100,4096)
    header(4,1,6,0x3000,0x3000,0x100,0x900,4096)
    copy(d[0x3100:],[]byte("\x00.shstrtab\x00"))
    s:=0x3240;put32(d,s,1);put32(d,s+4,3);put64(d,s+24,0x3100);put64(d,s+32,11);put64(d,s+48,1)
    return d
}
func TestDedicatedPlacement(t *testing.T) {
    d:=fixture(); before:=bytes.Clone(d)
    e:=parse(d,false); p:=dedicatedPlacement(e)
    if p.table!=0x700 || p.size!=336 || p.off!=0x4000 || p.va!=0x4000 {t.Fatalf("unexpected placement: %+v",p)}
    ctl:=bytes.Repeat([]byte{0xa5},controllerSize)
    out:=addExecutableSegment(d,e,p,ctl)
    pe:=parse(out,false)
    if len(pe.loads)!=5 || pe.mapping(p.va,len(ctl),5)!=p.off || !bytes.Equal(out[p.off:],ctl) || !bytes.Equal(d,before) {
        t.Fatal("incorrect mapping/payload or input changed")
    }
}
func TestDedicatedReject(t *testing.T) {
    for _, c:=range []struct{name string; mutate func([]byte)}{
        {"occupied padding",func(d []byte){d[0x700]=1}},
        {"insufficient header padding",func(d []byte){put64(d,64+56+32,0xff0);put64(d,64+56+40,0xff0)}},
        {"wrong alignment",func(d []byte){put64(d,64+2*56+48,8192)}},
        {"invalid PHDR",func(d []byte){put32(d,64,4)}},
    } {
        t.Run(c.name,func(t *testing.T){
            defer func(){ if _,ok:=recover().(reject);!ok {t.Error("expected guarded rejection")} }()
            d:=fixture();c.mutate(d);dedicatedPlacement(parse(d,false))
        })
    }
}
