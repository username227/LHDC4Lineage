// Android/desktop implementation of the guarded LHDC native patch generator.
// No mount operations; inputs are immutable; only reviewed dependency layouts are authorized.
package main

import (
	"bytes"
	"context"
	"crypto/sha256"
	_ "embed"
	"encoding/binary"
	"encoding/hex"
	"encoding/json"
	"fmt"
	"hash/crc32"
	"io"
	"os"
	"os/exec"
	"path/filepath"
	"sort"
	"strconv"
	"time"
	"unicode/utf8"
)

//go:embed native-locator-recipe.json
var locatorJSON []byte

//go:embed native-generator-recipe.json
var generatorJSON []byte

const maxFile = 128 << 20
const maxDebug = 64 << 20
const controllerSize = 748

type reject string

func req(ok bool, why string) {
	if !ok {
		panic(reject(why))
	}
}
func span(d []byte, off, n int) []byte {
	req(off >= 0 && off <= len(d) && n >= 0 && n <= len(d)-off, "ELF range outside file")
	return d[off : off+n]
}
func u16(d []byte, o int) int    { return int(binary.LittleEndian.Uint16(span(d, o, 2))) }
func u32(d []byte, o int) uint32 { return binary.LittleEndian.Uint32(span(d, o, 4)) }
func u64(d []byte, o int) int {
	v := binary.LittleEndian.Uint64(span(d, o, 8))
	req(v <= 1<<48, "ELF integer out of range")
	return int(v)
}
func put32(d []byte, o int, v uint32) { binary.LittleEndian.PutUint32(span(d, o, 4), v) }
func put64(d []byte, o, v int)        { binary.LittleEndian.PutUint64(span(d, o, 8), uint64(v)) }
func cs(d []byte, o int) string {
	req(o >= 0 && o < len(d), "string offset")
	n := bytes.IndexByte(d[o:], 0)
	req(n >= 0, "unterminated string")
	return string(d[o : o+n])
}
func overlap(a, n, b, m int) bool { return n > 0 && m > 0 && a < b+m && b < a+n }
func unique(d, n []byte, label string) int {
	req(len(n) > 0, "empty signature")
	p := bytes.Index(d, n)
	req(p >= 0 && bytes.Index(d[p+1:], n) < 0, "missing or ambiguous signature: "+label)
	return p
}
func hexbytes(s string) []byte {
	b, e := hex.DecodeString(s)
	req(e == nil, "invalid recipe hex")
	return b
}
func digest(d []byte) string { return fmt.Sprintf("%x", sha256.Sum256(d)) }
func sign(v uint32, b uint) int {
	if v&(1<<(b-1)) != 0 {
		return int(v) - (1 << b)
	}
	return int(v)
}
func adrp(w uint32, pc, reg int) int {
	req(w&0x9f00001f == 0x90000000|uint32(reg), "unexpected ADRP instruction")
	return (pc &^ 4095) + (sign(((w>>5)&0x7ffff)<<2|((w>>29)&3), 21) << 12)
}
func page(pc, target, reg int) uint32 {
	p := ((target &^ 4095) - (pc &^ 4095)) / 4096
	req(p >= -(1<<20) && p < 1<<20 && reg >= 0 && reg < 31, "ADRP out of range")
	i := uint32(p) & 0x1fffff
	return 0x90000000 | ((i & 3) << 29) | ((i >> 2) << 5) | uint32(reg)
}
func branch(pc, target int, link bool) uint32 {
	d := target - pc
	req(pc%4 == 0 && target%4 == 0 && d >= -(1<<27) && d < 1<<27, "branch out of range or unaligned")
	w := uint32(0x14000000)
	if link {
		w = 0x94000000
	}
	return w | uint32(d/4)&0x3ffffff
}

type section [10]int // name,type,flags,addr,offset,size,link,info,align,entsize
type load struct{ pos, flags, off, va, fs, ms, align int }
type program struct{ typ, off, va, fs, ms int }
type elf struct {
	d        []byte
	sections []section
	names    []string
	loads    []load
	programs []program
	shoff    int
}

func parse(d []byte, mini bool) *elf {
	req(bytes.Equal(span(d, 0, 7), []byte{127, 'E', 'L', 'F', 2, 1, 1}) && u16(d, 16) == 3 && u16(d, 18) == 183 && u32(d, 20) == 1 && u16(d, 52) == 64 && u16(d, 54) == 56 && u16(d, 58) == 64, "unsupported ELF header")
	phoff, shoff, phnum, shnum, shstr := u64(d, 32), u64(d, 40), u16(d, 56), u16(d, 60), u16(d, 62)
	req(shnum > 0 && shnum <= 4096 && shstr > 0 && shstr < shnum && shoff >= 64, "unsupported section table")
	span(d, shoff, shnum*64)
	e := &elf{d: d, shoff: shoff}
	for i := 0; i < shnum; i++ {
		p := shoff + i*64
		s := section{int(u32(d, p)), int(u32(d, p+4)), u64(d, p+8), u64(d, p+16), u64(d, p+24), u64(d, p+32), int(u32(d, p+40)), int(u32(d, p+44)), u64(d, p+48), u64(d, p+56)}
		if s[1] != 8 {
			span(d, s[4], s[5])
		}
		e.sections = append(e.sections, s)
	}
	st := e.sections[shstr]
	req(st[1] == 3, "invalid section names")
	names := e.sd(st)
	for _, s := range e.sections {
		e.names = append(e.names, cs(names, s[0]))
	}
	req((mini && phnum == 0) || (!mini && phnum > 0 && phnum <= 256 && phoff >= 64), "unsupported program table")
	span(d, phoff, phnum*56)
	for i := 0; i < phnum; i++ {
		p := phoff + i*56
		t := int(u32(d, p))
		l := load{p, int(u32(d, p+4)), u64(d, p+8), u64(d, p+16), u64(d, p+32), u64(d, p+40), u64(d, p+48)}
		e.programs = append(e.programs, program{t, l.off, l.va, l.fs, l.ms})
		if t != 1 {
			continue
		}
		span(d, l.off, l.fs)
		req(l.fs <= l.ms && l.align > 0 && l.align&(l.align-1) == 0 && l.off%l.align == l.va%l.align, "invalid load segment")
		for _, a := range e.loads {
			req(!overlap(a.off, a.fs, l.off, l.fs) && !overlap(a.va, a.ms, l.va, l.ms), "overlapping load segments")
		}
		e.loads = append(e.loads, l)
	}
	return e
}
func (e *elf) sd(s section) []byte {
	req(s[1] != 8, "NOBITS has no file data")
	return span(e.d, s[4], s[5])
}
func (e *elf) sec(name string) section {
	var s section
	n := 0
	for i, v := range e.names {
		if v == name {
			s = e.sections[i]
			n++
		}
	}
	req(n == 1, "missing or ambiguous section "+name)
	return s
}
func (e *elf) mapping(va, n, flags int) int {
	off, count := 0, 0
	for _, s := range e.loads {
		if s.flags == flags && s.va <= va && va+n <= s.va+s.fs {
			off = s.off + va - s.va
			count++
		}
	}
	req(count == 1, "invalid load mapping")
	return off
}
func (e *elf) reverse(off, n, flags int) int {
	va, count := 0, 0
	for _, s := range e.loads {
		if s.flags == flags && s.off <= off && off+n <= s.off+s.fs {
			va = s.va + off - s.off
			count++
		}
	}
	req(count == 1, "invalid reverse mapping")
	return va
}

type symbol struct {
	name                string
	info, idx, va, size int
}

func (e *elf) symbols(table string) []symbol {
	s := e.sec(table)
	t := 11
	if table == ".symtab" {
		t = 2
	}
	req(s[1] == t && s[9] == 24 && s[5]%24 == 0 && s[6] > 0 && s[6] < len(e.sections), "invalid symbol table")
	st := e.sections[s[6]]
	req(st[1] == 3, "invalid symbol string table")
	str := e.sd(st)
	d := e.sd(s)
	syms := make([]symbol, 0, len(d)/24)
	for p := 0; p < len(d); p += 24 {
		syms = append(syms, symbol{cs(str, int(u32(d, p))), int(d[p+4]), u16(d, p+6), u64(d, p+8), u64(d, p+16)})
	}
	return syms
}

type fnRecipe struct {
	Symbol string              `json:"symbol"`
	Size   int                 `json:"size"`
	Edits  [][]json.RawMessage `json:"edits"`
}
type dataRecipe struct {
	Name      string              `json:"name"`
	Signature string              `json:"signature"`
	Edits     [][]json.RawMessage `json:"edits"`
}
type locRecipe struct {
	Functions map[string]fnRecipe `json:"functions"`
	Data      []dataRecipe        `json:"data"`
}
type guardSet struct {
	Digests  []string `json:"digests"`
	Geometry string   `json:"geometry"`
}
type genRecipe struct {
	Static   map[string]string `json:"static_edits"`
	Template string            `json:"controller_template"`
	Guards   []guardSet        `json:"guard_sets"`
}

func str(v json.RawMessage) string {
	var s string
	req(json.Unmarshal(v, &s) == nil, "bad recipe string")
	return s
}
func num(v json.RawMessage) int {
	var n int
	req(json.Unmarshal(v, &n) == nil, "bad recipe number")
	return n
}

type fn struct {
	Offset int `json:"offset"`
	Size   int `json:"size"`
	VA     int `json:"va"`
}
type edit struct {
	Offset int `json:"offset"`
	Size   int `json:"size"`
}
type cave struct {
	Capacity int `json:"capacity"`
	Offset   int `json:"offset"`
	Size     int `json:"size"`
	VA       int `json:"va"`
}
type plan struct {
	Functions map[string]fn
	Edits     map[string]edit
	Cave      cave
	Deps      map[string]int
	Dedicated *placement
}

// XZ format specification: https://tukaani.org/xz/xz-file-format.txt
func xzVLI(d []byte, pos *int) int {
	v := uint64(0)
	for i := 0; i < 9; i++ {
		req(*pos < len(d), "truncated XZ VLI")
		b := d[*pos]
		*pos += 1
		v |= uint64(b&127) << uint(7*i)
		if b&128 == 0 {
			req((i == 0 || b != 0) && v <= uint64(maxDebug), "invalid XZ VLI")
			return int(v)
		}
	}
	req(false, "invalid XZ VLI")
	return 0
}

// Verify the LZMA2 chunk framing against the indexed compressed length.
// Otherwise a dishonest index could hide a second block header from the
// dictionary preflight while the streaming decoder discovers it itself.
func xzChunks(d []byte) {
	pos := 0
	for pos < len(d) {
		control := d[pos]
		pos++
		if control == 0 {
			req(pos == len(d), "XZ LZMA2 end marker disagrees with index")
			return
		}
		size := 0
		if control == 1 || control == 2 {
			h := span(d, pos, 2)
			size = int(binary.BigEndian.Uint16(h)) + 1
			pos += 2
		} else {
			req(control >= 0x80, "invalid XZ LZMA2 chunk control")
			h := span(d, pos, 4)
			size = int(binary.BigEndian.Uint16(h[2:])) + 1
			pos += 4
			if control >= 0xc0 {
				span(d, pos, 1)
				pos++
			}
		}
		span(d, pos, size)
		pos += size
	}
	req(false, "missing XZ LZMA2 end marker")
}

// Validate every indexed block before the decoder can allocate a dictionary.
// Accept single LZMA2 filters, as used by the reviewed mini-debug streams.
func xzBlock(block []byte, unpadded, output, checkSize int) {
	req(len(block) >= 12 && block[0] != 0, "invalid XZ block header")
	hs := (int(block[0]) + 1) * 4
	req(hs >= 8 && hs+checkSize < unpadded, "invalid XZ block header size")
	h := span(block, 0, hs)
	body := h[:hs-4]
	req(crc32.ChecksumIEEE(body) == u32(h, hs-4), "invalid XZ block header CRC")
	flags := h[1]
	req(flags&0x3f == 0, "unsupported XZ filter chain or block flags")
	pos := 2
	compressed := unpadded - hs - checkSize
	if flags&0x40 != 0 {
		req(xzVLI(body, &pos) == compressed, "XZ block compressed size mismatch")
	}
	if flags&0x80 != 0 {
		req(xzVLI(body, &pos) == output, "XZ block output size mismatch")
	}
	req(xzVLI(body, &pos) == 0x21 && xzVLI(body, &pos) == 1 && pos < len(body), "unsupported XZ filter")
	prop := body[pos]
	pos++
	// Property 40 denotes 4 GiB minus one and is never acceptable here.
	req(prop < 40 && uint64(2|prop&1)<<uint(prop/2+11) <= maxDebug, "XZ dictionary exceeds 64 MiB or is invalid")
	for _, b := range body[pos:] {
		req(b == 0, "invalid XZ block header padding")
	}
	xzChunks(block[hs : hs+compressed])
	for _, b := range block[hs+compressed : len(block)-checkSize] {
		req(b == 0, "invalid XZ block padding")
	}
}

// Validate a single complete stream and all indexed block headers. Reject
// trailing data, concatenated streams and excessive expansion.
func xzSize(d []byte) int {
	req(len(d) >= 24 && bytes.Equal(d[:6], []byte{0xfd, 0x37, 0x7a, 0x58, 0x5a, 0}), "invalid XZ header")
	req(d[6] == 0 && (d[7] == 0 || d[7] == 1 || d[7] == 4 || d[7] == 10) && crc32.ChecksumIEEE(d[6:8]) == u32(d, 8), "invalid XZ header flags")
	checkSize := map[byte]int{0: 0, 1: 4, 4: 8, 10: 32}[d[7]]
	f := d[len(d)-12:]
	req(f[10] == 'Y' && f[11] == 'Z' && bytes.Equal(f[8:10], d[6:8]) && crc32.ChecksumIEEE(f[4:10]) == u32(f, 0), "invalid XZ footer")
	indexSize := (int(u32(f, 4)) + 1) * 4
	req(indexSize >= 8 && indexSize <= len(d)-24, "invalid XZ index size")
	indexOff := len(d) - 12 - indexSize
	idx := d[indexOff : len(d)-12]
	body := idx[:len(idx)-4]
	req(body[0] == 0 && crc32.ChecksumIEEE(body) == u32(idx, len(body)), "invalid XZ index")
	pos := 1
	count := xzVLI(body, &pos)
	req(count > 0 && count <= (len(body)-pos)/2, "invalid XZ record count")
	blockOff, total := 12, 0
	for i := 0; i < count; i++ {
		b, n := xzVLI(body, &pos), xzVLI(body, &pos)
		req(b > 0 && b <= len(d) && n <= maxDebug-total, "invalid XZ block size")
		padded := (b + 3) &^ 3
		req(padded <= indexOff-blockOff, "invalid XZ block extent")
		xzBlock(span(d, blockOff, padded), b, n, checkSize)
		blockOff += padded
		total += n
	}
	req(blockOff == indexOff && len(body)-pos <= 3 && total > 0, "XZ stream length mismatch")
	for _, b := range body[pos:] {
		req(b == 0, "invalid XZ index padding")
	}
	return total
}

// Invoke BusyBox directly. The former RLIMIT_AS cap aborted on Android.
// Bound the dictionary, output and subprocess duration instead.
func decompress(bb string, d []byte) []byte {
	req(len(d) > 0 && len(d) <= maxDebug, "invalid compressed debug size")
	expectedSize := xzSize(d)
	ctx, cancel := context.WithTimeout(context.Background(), 4*time.Second)
	defer cancel()
	cmd := exec.CommandContext(ctx, bb, "xz", "-dc")
	cmd.Stdin = bytes.NewReader(d)
	pipe, err := cmd.StdoutPipe()
	req(err == nil, "cannot open xz pipe")
	req(cmd.Start() == nil, "cannot start xz")
	decoded, err := io.ReadAll(io.LimitReader(pipe, int64(expectedSize)+1))
	if err != nil || len(decoded) > expectedSize {
		_ = cmd.Process.Kill()
		_ = cmd.Wait()
		req(false, "oversized or unreadable mini debug stream")
	}
	err = cmd.Wait()
	req(ctx.Err() == nil, "mini debug decompression timed out")
	req(err == nil, fmt.Sprintf("mini debug decompression failed: %v", err))
	req(len(decoded) == expectedSize, "mini debug decompressed size mismatch")
	return decoded
}
func locate(e *elf, r locRecipe, bb string) plan {
	d := e.d
	s := e.sec(".gnu_debugdata")
	req(s[1] == 1 && s[2]&2 == 0 && s[5] > 0 && s[5] <= maxDebug, "invalid mini debug section")
	mini := parse(decompress(bb, e.sd(s)), true)
	symbols := mini.symbols(".symtab")
	text := e.sec(".text")
	mt := mini.sec(".text")
	req(mt[1] == 8 && mt[3] == text[3] && mt[5] == text[5], "mini debug text mismatch")
	req(text[1] == 1 && text[2]&6 == 6 && e.mapping(text[3], text[5], 5) == text[4], "invalid executable text")
	p := plan{Functions: map[string]fn{}, Edits: map[string]edit{}, Deps: map[string]int{}}
	for k, f := range r.Functions {
		var sym symbol
		n := 0
		for _, a := range symbols {
			if a.name == f.Symbol {
				sym = a
				n++
			}
		}
		req(n == 1, "missing or ambiguous symbol "+k)
		req(sym.info&15 == 2 && sym.idx > 0 && sym.idx < len(mini.sections) && mini.names[sym.idx] == ".text" && sym.va%4 == 0 && sym.size == f.Size && text[3] <= sym.va && sym.va+sym.size <= text[3]+text[5], "unexpected function layout "+k)
		o := e.mapping(sym.va, sym.size, 5)
		p.Functions[k] = fn{o, sym.size, sym.va}
		for _, v := range f.Edits {
			req(len(v) == 3, "invalid instruction recipe")
			key, rel, b := str(v[0]), num(v[1]), hexbytes(str(v[2]))
			req(rel >= 0 && rel+len(b) <= sym.size && bytes.Equal(span(d, o+rel, len(b)), b), "instruction signature mismatch: "+key)
			p.Edits[key] = edit{o + rel, len(b)}
		}
	}
	ro := e.sec(".rodata")
	req(ro[1] == 1 && ro[2]&7 == 2 && e.mapping(ro[3], ro[5], 4) == ro[4], "invalid rodata")
	for _, a := range r.Data {
		b := hexbytes(a.Signature)
		o := unique(d, b, a.Name)
		req(ro[4] <= o && o+len(b) <= ro[4]+ro[5], "data signature outside rodata")
		for _, v := range a.Edits {
			req(len(v) == 3, "invalid data recipe")
			k, rel, n := str(v[0]), num(v[1]), num(v[2])
			req(rel >= 0 && n > 0 && rel+n <= len(b), "invalid data recipe range")
			p.Edits[k] = edit{o + rel, n}
		}
	}
	rx := executable(e)
	end, va := rx.off+rx.fs, rx.va+rx.fs
	req(rx.fs == rx.ms && end%4 == 0 && va%4 == 0 && rx.align >= 4096, "unsupported executable segment end")
	nextO, nextV := len(d), 1<<48
	for _, a := range e.loads {
		if a != rx && a.off >= end && a.off < nextO {
			nextO = a.off
		}
		if a != rx && a.va >= va && a.va < nextV {
			nextV = a.va
		}
	}
	if nextO-end < controllerSize || nextV-va < controllerSize {
        p.Dedicated = dedicatedPlacement(e)
        p.Cave = cave{controllerSize, p.Dedicated.off, controllerSize, p.Dedicated.va}
    } else {
		req(nextO-end >= controllerSize && nextV-va >= controllerSize && nextO-end <= rx.align && nextO%rx.align == 0 && nextV%rx.align == 0, "insufficient executable padding")
		for _, b := range span(d, end, nextO-end) {
			req(b == 0, "executable padding occupied")
		}
		for _, s := range e.sections {
			req(s[1] == 8 || !overlap(end, controllerSize, s[4], s[5]), "controller overlaps file section")
			req(s[2]&2 == 0 || !overlap(va, controllerSize, s[3], s[5]), "controller overlaps allocated section")
		}
		for _, a := range e.programs {
			req(!overlap(end, controllerSize, a.off, a.fs) && !overlap(va, controllerSize, a.va, a.ms), "controller overlaps segment")
		}
		req(!overlap(end, controllerSize, e.shoff, len(e.sections)*64), "controller overlaps section table")
		p.Cave = cave{nextO - end, end, controllerSize, va}
		p.Edits["chunk00"] = edit{rx.pos + 32, 16}
		p.Edits["chunk28"] = edit{end, controllerSize}
    }
	rela, plt, dyn := e.sec(".rela.plt"), e.sec(".plt"), e.symbols(".dynsym")
	req(rela[1] == 4 && rela[9] == 24 && rela[5]%24 == 0 && rela[6] > 0 && rela[6] < len(e.sections) && e.sections[rela[6]] == e.sec(".dynsym"), "invalid PLT relocations")
	req(plt[1] == 1 && plt[2]&6 == 6 && e.mapping(plt[3], plt[5], 5) == plt[4] && plt[5] == 32+16*(rela[5]/24), "unexpected PLT layout")
	rd := e.sd(rela)
	count, got, logVA := 0, 0, 0
	for o := 0; o < len(rd); o += 24 {
		idx := int(u32(rd, o+12))
		req(idx < len(dyn), "bad relocation symbol")
		if dyn[idx].name == "__android_log_print" {
			req(u32(rd, o+8) == 1026 && u64(rd, o+16) == 0, "unexpected log relocation")
			count++
			got = u64(rd, o)
			logVA = plt[3] + 32 + 16*(o/24)
		}
	}
	req(count == 1, "missing or ambiguous log relocation")
	o := e.mapping(logVA, 16, 5)
	a, b, c, z := u32(d, o), u32(d, o+4), u32(d, o+8), u32(d, o+12)
	pg := adrp(a, logVA, 16)
	req(b&0xffc003ff == 0xf9400211 && c&0xffc003ff == 0x91000210 && z == 0xd61f0220 && pg+int((b>>10)&4095)*8 == got && pg+int((c>>10)&4095) == got, "log PLT stub mismatch")
	e.mapping(got, 8, 6)
	send := p.Functions["send"]
	gp := adrp(u32(d, send.Offset+0x980), send.VA+0x980, 20)
	writable := false
	for _, s := range e.loads {
		if s.flags == 6 && s.va <= gp+0xbd4 && gp+0xc90 <= s.va+s.ms {
			writable = true
		}
	}
	req(writable, "globals candidate not writable")
	p.Deps = map[string]int{"native_setter_va": p.Functions["setter"].VA, "log_print_va": logVA, "globals_page_candidate": gp}
    first,last := 0,29
    if p.Dedicated != nil { first,last = 1,28 }
    req(len(p.Edits) == last-first, "incomplete edit plan")
    for i := first; i < last; i++ {
        a, ok := p.Edits[fmt.Sprintf("chunk%02d", i)]
        req(ok, "missing edit")
        for j := i+1; j < last; j++ {
            b := p.Edits[fmt.Sprintf("chunk%02d", j)]
            req(!overlap(a.Offset, a.Size, b.Offset, b.Size), "overlapping edits")
        }
    }
	return p
}

type placement struct { table, size, off, va int }

func alignUp(n, a int) int { return (n+a-1)&^(a-1) }

func dedicatedPlacement(e *elf) *placement {
    d := e.d
    req(len(e.loads)==4,"unsupported dedicated load count")
    for i, a := range e.loads {
        req(a.flags==[]int{4,5,6,6}[i] && a.align==4096 && a.off%4096==0 && a.va%4096==0,"unsupported dedicated load geometry")
    }
    ro,rx := e.loads[0],e.loads[1]
    req(ro.off==0 && ro.va==0 && ro.fs==ro.ms && rx.off==rx.va,"unsupported header mapping")
    phoff,phnum := u64(d,32),u16(d,56)
    req(phoff==64 && phnum<256 && e.programs[0]==(program{6,phoff,phoff,phnum*56,phnum*56}),"unsupported PHDR")
    count:=0; for _,a:=range e.programs { if a.typ==6 { count++ } }
    req(count==1,"ambiguous PHDR")
    table,size:=alignUp(ro.fs,8),(phnum+1)*56
    end:=table+size
    req(end<=rx.off && end<=rx.va && end<=alignUp(ro.fs,4096),"no safe PHDR padding")
    for _,b:=range span(d,ro.fs,rx.off-ro.fs) { req(b==0,"PHDR padding occupied") }
    for _,a:=range e.sections {
        req(a[1]==8 || !overlap(ro.fs,end-ro.fs,a[4],a[5]),"PHDR overlaps section")
        req(a[2]&2==0 || !overlap(ro.fs,end-ro.fs,a[3],a[5]),"PHDR overlaps allocated section")
    }
    for _,a:=range e.programs {
        req(!overlap(ro.fs,end-ro.fs,a.off,a.fs) && !overlap(ro.fs,end-ro.fs,a.va,a.ms),"PHDR overlaps segment")
    }
    req(!overlap(ro.fs,end-ro.fs,e.shoff,len(e.sections)*64),"PHDR overlaps section table")
    maxVA:=0
    for _,a:=range e.loads { if a.va+a.ms>maxVA { maxVA=a.va+a.ms } }
    off,va:=alignUp(len(d),4096),alignUp(maxVA,4096)
    req(off+controllerSize<=maxFile && va+controllerSize<1<<48,"dedicated segment out of bounds")
    return &placement{table,size,off,va}
}

func addExecutableSegment(patched []byte, e *elf, p *placement, ctl []byte) []byte {
    d:=e.d
    phoff,phnum:=u64(d,32),u16(d,56)
    table:=make([]byte,0,p.size)
    for i:=0;i<phnum;i++ {
        pos:=phoff+i*56
        h:=bytes.Clone(span(d,pos,56))
        if i==0 {
            for _,o:=range []int{8,16,24} { put64(h,o,p.table) }
            put64(h,32,p.size); put64(h,40,p.size)
        }
        if pos==e.loads[0].pos {
            put64(h,32,p.table+p.size); put64(h,40,p.table+p.size)
        }
        table=append(table,h...)
        if pos==e.loads[len(e.loads)-1].pos {
            a:=make([]byte,56)
            put32(a,0,1); put32(a,4,5)
            put64(a,8,p.off); put64(a,16,p.va); put64(a,24,p.va)
            put64(a,32,len(ctl)); put64(a,40,len(ctl)); put64(a,48,4096)
            table=append(table,a...)
        }
    }
    req(len(table)==p.size,"PHDR count mismatch")
    out:=make([]byte,p.off+len(ctl))
    copy(out,patched)
    put64(out,32,p.table)
    binary.LittleEndian.PutUint16(span(out,56,2),uint16(phnum+1))
    copy(span(out,p.table,p.size),table)
    copy(span(out,p.off,len(ctl)),ctl)
    pe:=parse(out,false)
    req(len(pe.loads)==5 && pe.programs[0]==(program{6,p.table,p.table,p.size,p.size}) &&
        pe.mapping(p.table,p.size,4)==p.table && pe.mapping(p.va,len(ctl),5)==p.off,"invalid dedicated mappings")
    for i,b:=range e.loads {
        a:=pe.loads[i]
        req(a.flags==b.flags && a.off==b.off && a.va==b.va && a.align==b.align,"original load changed")
        if i==0 { req(a.fs==p.table+p.size && a.ms==a.fs,"bad header load") } else {
            req(a.fs==b.fs && a.ms==b.ms,"original load size changed")
        }
    }
    reverse:=bytes.Clone(out[:len(d)])
    for _,a:=range [][2]int{{32,8},{56,2},{p.table,p.size}} {
        copy(span(reverse,a[0],a[1]),span(patched,a[0],a[1]))
    }
    req(bytes.Equal(reverse,patched) && bytes.Equal(out[p.off:],ctl),"dedicated reverse delta")
    for _,b:=range out[len(d):p.off] { req(b==0,"unexpected appended padding") }
    return out
}

func executable(e *elf) load {
	var l load
	n := 0
	for _, s := range e.loads {
		if s.flags == 5 {
			l = s
			n++
		}
	}
	req(n == 1, "ambiguous executable segment")
	return l
}
func rwLoads(e *elf) []load {
	var rw []load
	for _, s := range e.loads {
		if s.flags == 6 {
			rw = append(rw, s)
		}
	}
	sort.Slice(rw, func(i, j int) bool { return rw[i].pos < rw[j].pos })
	req(len(rw) == 2 && len(e.loads) == 4, "unreviewed load geometry")
	return rw
}
func authorize(e *elf, p plan, r genRecipe) {
	d := e.d
	f := p.Functions
	ro, dyn, plt, note := e.sec(".rodata"), e.sec(".dynsym"), e.sec(".plt"), e.sec(".note.android.ident")
	rw := rwLoads(e)
	req(note[4] == u64(d, 32)+56*u16(d, 56) && note[4] >= 48, "unexpected header boundary")
	regions := [][2]int{{0, 40}, {48, note[4] - 48}, {dyn[4], ro[4] + ro[5] - dyn[4]}, {f["setter"].Offset - 61556, 62000}, {f["user"].Offset, f["user"].Size}, {f["negotiation"].Offset - 12388, 32156}, {plt[4], plt[5]}, {p.Cave.Offset, p.Cave.Capacity}, {rw[0].off, rw[0].fs}, {rw[1].off, rw[1].fs}}
    if p.Dedicated != nil {
        first, rx := e.loads[0], e.loads[1]
        rxEnd := rx.off + rx.fs
        nextOff := len(d)
        for _, a := range e.loads {
            if a != rx && a.off >= rxEnd && a.off < nextOff { nextOff = a.off }
        }
        regions[7] = [2]int{rxEnd, nextOff-rxEnd}
        roEnd := first.off + first.fs
        regions = append(regions, [2]int{roEnd,rx.off-roEnd})
        req(roEnd <= p.Dedicated.table && p.Dedicated.table+p.Dedicated.size <= rx.off,
            "unguarded program header destination")
    }
	var hashes []string
	for _, a := range regions {
		hashes = append(hashes, digest(span(d, a[0], a[1])))
	}
	// Canonical JSON matches the Python geometry digest: field names and map
	// keys are sorted; all allocated section fields have the same integer form.
	var mapped [][]any
	for i, s := range e.sections {
		if s[2]&2 != 0 {
			req(utf8.ValidString(e.names[i]), "invalid section name")
			mapped = append(mapped, []any{e.names[i], s[1:]})
		}
	}
	geometry := map[string]any{"regions": regions, "functions": p.Functions, "edits": p.Edits, "controller": p.Cave, "dependencies": p.Deps, "allocated_sections": mapped}
    if p.Dedicated != nil {
        // The appended file offset depends on nonallocated file length, not
        // runtime compatibility. Keep all mapped addresses and PHDR geometry.
        c := p.Cave
        c.Offset = 0
        geometry["controller"] = c
        geometry["dedicated"] = map[string]int{"table":p.Dedicated.table,"table_size":p.Dedicated.size}
    }
	var buf bytes.Buffer
	enc := json.NewEncoder(&buf)
	enc.SetEscapeHTML(false)
	req(enc.Encode(geometry) == nil, "geometry encoding")
	gd := digest(bytes.TrimSuffix(buf.Bytes(), []byte("\n")))
	n := 0
	for _, g := range r.Guards {
		if len(g.Digests) != len(hashes) {
			continue
		}
		equal := true
		for i, h := range hashes {
			if h != g.Digests[i] {
				equal = false
			}
		}
		if equal && gd == g.Geometry {
			n++
		}
	}
	req(n == 1, "dependency guards or geometry do not match one reviewed layout")
	for k, a := range p.Edits {
		i, err := strconv.Atoi(k[5:])
		req(err == nil, "bad edit key")
		region := 7
		switch {
		case i == 0:
			region = 1
		case i <= 7:
			region = 2
		case i == 8:
			region = 4
		case i <= 27:
			region = 5
		}
		g := regions[region]
		req(g[0] <= a.Offset && a.Offset+a.Size <= g[0]+g[1], "unguarded edit "+k)
	}
	for k, a := range f {
		region := 5
		if k == "setter" {
			region = 3
		}
		if k == "user" {
			region = 4
		}
		g := regions[region]
		req(g[0] <= a.Offset && a.Offset+a.Size <= g[0]+g[1], "unguarded function "+k)
	}
	gp := p.Deps["globals_page_candidate"]
	bss := e.sec(".bss")
	req(bss[1] == 8 && bss[2]&7 == 3 && rw[1].va+rw[1].fs <= bss[3] && bss[3]+bss[5] == rw[1].va+rw[1].ms && bss[3] <= gp+0xbd4 && gp+0xc90 <= bss[3]+bss[5], "unexpected globals storage")
}
func generate(d []byte, bb string) []byte {
	var lr locRecipe
	var gr genRecipe
	req(json.Unmarshal(locatorJSON, &lr) == nil && json.Unmarshal(generatorJSON, &gr) == nil, "invalid embedded recipes")
	e := parse(d, false)
	p := locate(e, lr, bb)
    if p.Dedicated != nil {
        req(os.Getpagesize()==4096,"dedicated layout requires 4 KiB runtime pages")
    }
    authorize(e,p,gr)
	send := p.Functions["send"]
	dst := map[string]int{"setter": p.Deps["native_setter_va"], "log": p.Deps["log_print_va"], "globals": p.Deps["globals_page_candidate"]}
	for k, rel := range map[string]int{"return": 0xaf4, "cond": 0x990, "resumePacket": 0x8e4, "packet": 0x828, "resumeReject": 0x958, "reject": 0x914} {
		req(rel%4 == 0 && rel+4 <= send.Size && e.mapping(send.VA+rel, 4, 5) == send.Offset+rel, "bad return site")
		dst[k] = send.VA + rel
	}
	ctl := hexbytes(gr.Template)
	req(len(ctl) == controllerSize && len(ctl) <= p.Cave.Capacity, "controller size")
	fix := []struct {
		off       int
		kind, key string
	}{{0x220, "bl", "setter"}, {0x244, "bl", "log"}, {0x264, "b", "return"}, {0x274, "b", "cond"}, {0x278, "adrp", "globals"}, {0x288, "b", "resumePacket"}, {0x290, "b", "packet"}, {0x294, "adrp", "globals"}, {0x2a4, "b", "resumeReject"}, {0x2ac, "b", "reject"}}
	for _, f := range fix {
		pc, target := p.Cave.VA+f.off, dst[f.key]
		var w uint32
		if f.kind == "adrp" {
			req(u32(ctl, f.off) == 0x90000008, "bad controller ADRP template")
			w = page(pc, target, 8)
			req(adrp(w, pc, 8) == target, "ADRP verification")
		} else {
			tmpl := uint32(0x14000000)
			if f.kind == "bl" {
				tmpl = 0x94000000
			}
			req(u32(ctl, f.off) == tmpl, "bad branch template")
			w = branch(pc, target, f.kind == "bl")
			req(pc+sign(w&0x3ffffff, 26)*4 == target, "branch verification")
		}
		put32(ctl, f.off, w)
	}
	repl := map[string][]byte{}
	for k, v := range gr.Static {
		repl[k] = hexbytes(v)
	}
	req(len(repl) == 23, "invalid fixed recipe")
	for i := 1; i <= 24; i++ {
		if i != 17 {
			_, ok := repl[fmt.Sprintf("chunk%02d", i)]
			req(ok, "missing fixed recipe")
		}
	}
	site := p.Edits["chunk17"].Offset
	pc := e.reverse(site, 8, 5)
	a, b := u32(d, site), u32(d, site+4)
	orig := adrp(a, pc, 12) + int((b>>10)&4095)
	req(b&0xffc003ff == 0x9100018c && cs(d, e.mapping(orig, 1, 4)) == "LOW 0 (64 Kbps)", "unexpected diagnostic reference")
	needle := []byte("HIGH (900 Kbps)\x00")
	o := unique(d, needle, "replacement diagnostic")
	ro := e.sec(".rodata")
	req(ro[4] <= o && o+len(needle) <= ro[4]+ro[5], "diagnostic outside rodata")
	target := e.reverse(o, len(needle), 4)
	enc := make([]byte, 8)
	put32(enc, 0, page(pc, target, 12))
	put32(enc, 4, 0x9100018c|uint32(target&4095)<<10)
	req(enc[7] == d[site+7], "unexpected diagnostic trailing byte")
	repl["chunk17"] = enc[:7]
	for k, entry := range map[string]int{"chunk25": 0x278, "chunk26": 0x294, "chunk27": 0} {
		a := p.Edits[k]
		pc := e.reverse(a.Offset, 4, 5)
		enc := make([]byte, 4)
		put32(enc, 0, branch(pc, p.Cave.VA+entry, false))
		repl[k] = enc
	}
    if p.Dedicated==nil {
		rx := executable(e)
		req(p.Edits["chunk00"].Offset == rx.pos+32 && rx.fs == rx.ms && rx.off+rx.fs == p.Cave.Offset, "bad segment extent")
		enc = make([]byte, 16)
		put64(enc, 0, rx.fs+len(ctl))
		put64(enc, 8, rx.fs+len(ctl))
		repl["chunk00"] = enc
		repl["chunk28"] = ctl
    }
	req(len(repl) == len(p.Edits), "incomplete replacements")
	out := bytes.Clone(d)
	var ranges []edit
	for k, v := range repl {
		a, ok := p.Edits[k]
		req(ok && len(v) == a.Size, "replacement size mismatch "+k)
		copy(span(out, a.Offset, a.Size), v)
		ranges = append(ranges, a)
	}
	req(!bytes.Equal(out, d), "unchanged output")
	sort.Slice(ranges, func(i, j int) bool { return ranges[i].Offset < ranges[j].Offset })
	prev := 0
	reverse := bytes.Clone(out)
	for _, a := range ranges {
		req(prev <= a.Offset && bytes.Equal(d[prev:a.Offset], out[prev:a.Offset]), "unexpected diff")
		copy(span(reverse, a.Offset, a.Size), span(d, a.Offset, a.Size))
		prev = a.Offset + a.Size
	}
	req(bytes.Equal(d[prev:], out[prev:]) && bytes.Equal(reverse, d), "reverse delta mismatch")
	if p.Dedicated!=nil { out=addExecutableSegment(out,e,p.Dedicated,ctl) }
	pe := parse(out, false)
	req(len(pe.sections) == len(e.sections) && pe.mapping(p.Cave.VA, len(ctl), 5) == p.Cave.Offset, "invalid generated ELF")
	for i, s := range pe.sections {
		req(s == e.sections[i], "section changed")
	}
	for i, k := range []string{"chunk01", "chunk02", "chunk03"} {
		want := []uint32{64, 256, 320, 400, 500, 600, 700, 800, 900, 900}
		if i == 2 {
			want[9] = 1000
		}
		o := p.Edits[k].Offset - 4
		for j, w := range want {
			req(u32(out, o+j*4) == w, "bad output bitrate table")
		}
	}
	return out
}
func run() (status int) {
	defer func() {
		if v := recover(); v != nil {
			if r, ok := v.(reject); ok {
				fmt.Fprintln(os.Stderr, "REJECT:", r)
				status = 1
			} else {
				panic(v)
			}
		}
	}()
	if len(os.Args) != 4 {
		fmt.Fprintln(os.Stderr, "usage: native-patcher INPUT OUTPUT BUSYBOX")
		return 2
	}
	in, out, bb := os.Args[1], os.Args[2], os.Args[3]
	req(filepath.IsAbs(bb), "BusyBox path must be absolute")
	f, err := os.Open(in)
	req(err == nil, "cannot open input")
	defer f.Close()
	st, err := f.Stat()
	req(err == nil && st.Mode().IsRegular() && st.Size() > 0 && st.Size() <= maxFile, "invalid input size or type")
	d, err := io.ReadAll(io.LimitReader(f, maxFile+1))
	req(err == nil && len(d) <= maxFile && int64(len(d)) == st.Size(), "input read failed")
	result := generate(d, bb)
	// Exact known-input output checks are assertions, never compatibility selectors.
	switch digest(d) {
	case "cdfee746d73adbc50d38de18c28fe6a3202dabd83ff3f5a859df46bb6b46f07b":
		req(digest(result) == "718dc638a60177bba118973889d7218d5c51867cee4ca4b9c7be0ead92c4e707", "known December 18 output mismatch")
	case "09a611a604769e60b4ae7f4b22c567b0d50098912d6594f15d311329599eae0c":
		req(digest(result) == "cfdec62853fa825fb429a11c70f29fa104373a06f73c83ba379b6a00e27fc676", "known November output mismatch")
	case "1d10e5d43cda3231e1b2eb67284e367b3d2898ee63f9f4e46e590b4d3697621b":
		req(digest(result) == "a9e49c56b41c87f0a79912695df4e3546302c267aa33f655ccd37b878a2bc5e4", "known December output mismatch")
	}
	current, err := os.Open(in)
	req(err == nil, "input disappeared")
	now, err := io.ReadAll(io.LimitReader(current, maxFile+1))
	current.Close()
	req(err == nil && bytes.Equal(now, d), "input changed during patching")
	o, err := os.OpenFile(out, os.O_WRONLY|os.O_CREATE|os.O_EXCL, 0600)
	req(err == nil, "output exists or cannot create output")
	ok := false
	defer func() {
		if !ok {
			_ = os.Remove(out)
		}
	}()
	n, err := o.Write(result)
	closeErr := o.Close()
	req(err == nil && n == len(result) && closeErr == nil, "output write failed")
	check, err := os.ReadFile(out)
	req(err == nil && bytes.Equal(check, result), "output verification failed")
	ok = true
	fmt.Fprintf(os.Stderr, "DYNAMIC SOURCE=%s PATCHED=%s\n", digest(d), digest(result))
	return 0
}
func main() { os.Exit(run()) }

